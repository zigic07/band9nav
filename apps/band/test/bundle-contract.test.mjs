import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { readFile } from "node:fs/promises"
import { fileURLToPath } from "node:url"
import test from "node:test"
import { inflateSync } from "node:zlib"

const root = new URL("../", import.meta.url)

function rgbaPixels(png) {
  const width = png.readUInt32BE(16), height = png.readUInt32BE(20)
  const compressed = []
  for (let offset = 8; offset < png.length;) {
    const length = png.readUInt32BE(offset)
    if (png.toString("ascii", offset + 4, offset + 8) === "IDAT") compressed.push(png.subarray(offset + 8, offset + 8 + length))
    offset += length + 12
  }
  const rows = inflateSync(Buffer.concat(compressed))
  const stride = width * 4 + 1
  for (let y = 0; y < height; y += 1) assert.equal(rows[y * stride], 0, `row ${y} must use PNG filter 0`)
  return {
    width,
    height,
    pixel: (x, y) => [...rows.subarray(y * stride + 1 + x * 4, y * stride + 1 + x * 4 + 4)]
  }
}

test("manifest pins BlueBandMap identity and a single Band 9 page", async () => {
  const manifest = JSON.parse(await readFile(new URL("src/manifest.json", root), "utf8"))
  assert.equal(manifest.package, "dev.lordierclaw.bluebandmap.band")
  assert.equal(manifest.name, "BlueBandMap")
  assert.equal(manifest.versionName, "0.7.0")
  assert.equal(manifest.versionCode, 40)
  assert.equal(manifest.minAPILevel, 1)
  assert.equal(manifest.config.designWidth, 192)
  assert.deepEqual(Object.keys(manifest.router.pages), ["pages/index"])
  assert.deepEqual(manifest.features, [
    { name: "system.interconnect" },
    { name: "system.file" },
    { name: "system.brightness" },
    { name: "system.vibrator" }
  ])
})

test("page follows one-instance lifecycle and v1 envelope contract", async () => {
  const page = await readFile(new URL("src/pages/index/index.ux", root), "utf8")
  assert.match(page, /interconnect\.instance\(\)/)
  assert.match(page, /result\.status\s*===\s*1/)
  assert.doesNotMatch(page, /result\.data\.status|@system\.router/)
  assert.match(page, /onDestroy\s*\(\)/)
  assert.match(page, /onmessage\s*=\s*null/)
  assert.match(page, /ĐANG CHỜ KẾT NỐI…[\s\S]*\{\{ linkNote \}\}[\s\S]*if="\{\{ connected \}\}"/)
  assert.doesNotMatch(page, /CHECK CONNECTION|CALIBRATE DISPLAY|safe-area-calibration/)
  assert.match(page, /CHỜ LỆNH TỪ IPHONE…/)
  assert.match(page, /topic:\s*["']system\.echo["']/)
  assert.match(page, /MAX_ENVELOPE_BYTES:\s*1024/)
  assert.match(page, /MAX_RECENT_IDS:\s*64/)
  assert.match(page, /MAX_ASSET_BYTES:\s*8192/)
  assert.match(page, /MAP_WIDTH:\s*192/)
  assert.match(page, /MAP_HEIGHT:\s*490/)
  assert.match(page, /import interconnect from ["']@system\.interconnect["']/)
  assert.match(page, /import file from ["']@system\.file["']/)
  assert.match(page, /import brightness from ["']@system\.brightness["']/)
  assert.match(page, /import vibrator from ["']@system\.vibrator["']/)
  assert.doesNotMatch(page, /@system\.crypto|crypto\.atob|crypto\.hashDigest/)
  assert.doesNotMatch(page, /transform:rotate\(|transform-origin:/)
  assert.doesNotMatch(page, /transform:\s*JSON\.stringify\(\{\s*rotate:/)
  assert.match(page, /RPK 0\.7\.0/)
  assert.doesNotMatch(page, /<input[^>]+\/>|class="diagnostics"|ECHO PING|CLEAR EVENTS/)
  assert.match(page, /<image[^>]+for="\{\{ mapImages \}\}"[^>]+tid="token"[^>]+src="\{\{ \$item\.uri \}\}"[^>]+@complete="mapComplete\(\$item\.token\)"[^>]+@error="mapError\(\$item\.token\)"[^>]+\/>/)
  assert.doesNotMatch(page, /<image[^>]+for="\{\{ renderItems \}\}"/)
  assert.doesNotMatch(page, /<image[^>]+object-fit=/)
  assert.match(page, /\.map\s*\{[^}]*object-fit:\s*contain;/s)
  assert.match(page, /\.map-frame\s*\{[^}]*width:\s*192px;[^}]*height:\s*490px;/s)
  assert.doesNotMatch(page, /nav-shade\.png|class="nav-shade"|class="nav-panel(?:-shadow)?"/)
  assert.match(page, /navMarkerPath:\s*["']\/common\/marker-disc\.png["']/)
  assert.doesNotMatch(page, /marker-cursor/)
  assert.doesNotMatch(page, /\/common\/marker-[0-7]\.png/)
  assert.match(page, /<image class="nav-arrow"[^>]+src="\{\{ navArrowPath \}\}"/)
  assert.match(page, /<image class="nav-marker"[^>]+src="\{\{ navMarkerPath \}\}"/)
  assert.match(page, /<image class="nav-destination"[^>]+src="\{\{ navDestinationPath \}\}"/)
  assert.match(page, /safeMaskContains/)
  assert.doesNotMatch(page, /<div class="nav-marker"/)
  assert.doesNotMatch(page, /box-shadow\s*:/)
  assert.doesNotMatch(page, /linear-gradient\s*\(/)
  assert.doesNotMatch(page, /\.nav-panel(?:-shadow)?\s*\{/)
  assert.match(page, /statusVisible:\s*body\.status\s*!==\s*["']navigating["']/)
  assert.match(page, /\.nav-arrow\s*\{[^}]*width:\s*44px;[^}]*height:\s*56px;/s, "arrows keep the size they were drawn in")
  // Plain divs with absolute positions are what a real Band 9 has shown correctly so far.
  assert.doesNotMatch(page, /<stack|z-index\s*:/)
  assert.match(page, /\.nav-marker\s*\{[^}]*width:\s*42px;[^}]*height:\s*42px;/s)
})

test("generated HUD resources use the required PNG format at their display size", async () => {
  const expected = {
    ...Object.fromEntries(["straight", "left", "right", "uTurn", "roundabout", "arrive"]
      .map(name => [`maneuver-${name}.png`, [44, 56, 6]])),
    ...Object.fromEntries(Array.from({ length: 12 }, (_, index) => [`maneuver-roundabout-${index + 1}.png`, [44, 56, 6]])),
    ...Object.fromEntries(["straight", "left", "right"].map(direction => [`maneuver-roundabout-${direction}.png`, [44, 56, 6]])),
    "marker-disc.png": [42, 42, 6],
    "destination-pin.png": [28, 34, 3],
    "destination-edge.png": [28, 28, 3],
    ...Object.fromEntries(Array.from({ length: 8 }, (_, direction) => [`destination-edge-${direction}.png`, [24, 24, 6]]))
  }
  for (const [name, [width, height, colorType]] of Object.entries(expected)) {
    const png = await readFile(new URL(`src/common/${name}`, root))
    assert.deepEqual([png.readUInt32BE(16), png.readUInt32BE(20)], [width, height])
    assert.equal(png[24], 8)
    assert.equal(png[25], colorType)
  }
})

test("the position marker is a white disc whose blue arrow points straight up from the route", async () => {
  const { width, height, pixel } = rgbaPixels(await readFile(new URL("src/common/marker-disc.png", root)))
  assert.deepEqual([width, height], [42, 42])
  const blue = (x, y) => { const [r, g, b, a] = pixel(x, y); return a === 255 && r < 60 && g < 130 && b > 180 }
  const white = (x, y) => pixel(x, y).every(value => value >= 250)
  for (const [x, y] of [[0, 0], [41, 0], [0, 41], [41, 41]]) assert.equal(pixel(x, y)[3], 0, "round")
  assert.ok(blue(20, 9) && blue(21, 9), "the tip lies on the middle line of the route")
  assert.ok(white(20, 30) && white(21, 30), "the arrow's notch stays open")
  for (let y = 0; y < height; y += 1) for (let x = 0; x < 21; x += 1) {
    assert.equal(blue(x, y), blue(41 - x, y), `the arrow leans to one side at ${x},${y}`)
  }
  assert.ok([3, 38].every(x => white(x, 21)) && [3, 38].every(y => white(20, y)), "white around the arrow, on any map")
})

test("arrows are white and fill their picture, so that a glance is enough", async () => {
  for (const name of ["straight", "left", "right", "uTurn", "arrive", "roundabout", "roundabout-left", "roundabout-right", "roundabout-straight"]) {
    const { width, height, pixel } = rgbaPixels(await readFile(new URL(`src/common/maneuver-${name}.png`, root)))
    const xs = [], ys = []
    for (let y = 0; y < height; y += 1) for (let x = 0; x < width; x += 1) {
      const [red, green, blue, alpha] = pixel(x, y)
      if (alpha < 200) continue
      assert.ok(red > 240 && green > 240 && blue > 240, `${name} is not white at ${x},${y}`)
      xs.push(x); ys.push(y)
    }
    const extent = [Math.max(...xs) - Math.min(...xs) + 1, Math.max(...ys) - Math.min(...ys) + 1]
    assert.ok(Math.max(...extent) >= 36, `${name} is only ${extent} px large`)
  }
})

test("destination edge icons are contained 24px two-colour RGBA chevrons", async () => {
  for (let direction = 0; direction < 8; direction += 1) {
    const png = await readFile(new URL(`src/common/destination-edge-${direction}.png`, root))
    assert.equal(png[25], 6)
    const { width, height, pixel } = rgbaPixels(png)
    assert.deepEqual([width, height], [24, 24])
    const opaque = []
    const colors = new Set()
    for (let y = 0; y < height; y += 1) {
      for (let x = 0; x < width; x += 1) {
        const value = pixel(x, y)
        if (value[3] !== 0) {
          opaque.push([x, y])
          colors.add(value.join(","))
          assert.notDeepEqual(value.slice(0, 3), [255, 244, 194], "chevron must not contain the old tip dot")
        }
      }
    }
    assert.deepEqual([...colors].sort(), ["5,18,25,255", "255,190,50,255"].sort())
    assert.ok(opaque.length < width * height * 0.3, "chevron must remain an open stroke, not a filled blob")
    assert.ok(Math.min(...opaque.map(([x]) => x)) >= 1)
    assert.ok(Math.max(...opaque.map(([x]) => x)) <= 22)
    assert.ok(Math.min(...opaque.map(([, y]) => y)) >= 1)
    assert.ok(Math.max(...opaque.map(([, y]) => y)) <= 22)
  }
})

test("normal npm build keeps the Band entry firmware-safe", { timeout: 120000 }, async () => {
  const result = spawnSync("npm", ["run", "build"], {
    cwd: fileURLToPath(root),
    encoding: "utf8",
    // npm is a .cmd shim on Windows, which Node refuses to spawn without a shell.
    shell: process.platform === "win32"
  })
  const diagnostics = result.stdout + result.stderr
  assert.equal(result.status, 0, diagnostics)
  assert.doesNotMatch(diagnostics, /unsupport(?:ed)? attribute|unsupported (?:attribute|property)/i)
  assert.match(result.stdout, /verified .*\.0\.7\.0\.rpk/)

  const compiledEntry = await readFile(new URL("build/pages/index/index.js", root), "utf8")
  assert.equal(/\.\/src\/common\//.test(compiledEntry), false,
    "corridor helper must not reintroduce the custom module loader that breaks the firmware entry")
  assert.match(compiledEntry, /var __webpack_modules__ = \{\};/, "custom helper module table stays empty")
  assert.doesNotMatch(compiledEntry, /\.\/src\/common\/(?:render-protocol|vector-scene)\.js/, "page load must not start a custom module graph")
  assert.doesNotMatch(compiledEntry, /exports\.(?:validIdentifier|decodeBBMV)|Object\.freeze\(/, "page entry must not evaluate imported helper modules")
})
