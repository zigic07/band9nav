// Checks an unpacked Band 9 package before anybody installs it. Everything but the page, its
// arrows and its two new functions must be what v41 had, the package that stayed open on a real
// Band 9 (ADR 0026). The packed page must leave its waiting screen on each sign of the phone and
// show guidance, speed and limit from the phone's first message on (ADR 0027).
// Usage: node check-band9-rpk.mjs <unpacked rpk directory> <versionCode> [spare]
import assert from "node:assert/strict"
import { createHash } from "node:crypto"
import { readdir, readFile } from "node:fs/promises"
import { join, resolve } from "node:path"

const V41_SHELL = "e036b0ce1f0ea19dd53a8a6775fa73d81f9e3c20877a6da2cec225910d6998c3"
const PAGE = "pages/index/index.js"
// The spare package is for a Band that refuses the new functions. It must not even name them.
const spare = process.argv[4] === "spare"
const root = resolve(process.argv[2])
const version = process.argv[3]
const newFeatures = [{ name: "system.brightness" }, { name: "system.vibrator" }]
const sha256 = data => createHash("sha256").update(data).digest("hex")

async function list(directory) {
  const names = []
  for (const entry of await readdir(join(root, directory), { withFileTypes: true })) {
    if (entry.isDirectory()) names.push(...await list(`${directory}${entry.name}/`))
    else names.push(directory + entry.name)
  }
  return names
}

const names = (await list("")).sort()
assert.ok(names.includes("META-INF/CERT"), "the package is not signed")
const { features } = JSON.parse(await readFile(join(root, "manifest.json"), "utf8"))
assert.deepEqual(features, [{ name: "system.interconnect" }, { name: "system.file" }, ...(spare ? [] : newFeatures)])

const drawn = /^common\/(maneuver-.*|marker-.*)\.png$/
const sources = (await readdir(new URL("../src/common/", import.meta.url))).map(name => `common/${name}`).filter(name => drawn.test(name))
assert.deepEqual(names.filter(name => drawn.test(name)), sources.sort())
const shell = []
for (const name of names) {
  if (name === PAGE || name.startsWith("META-INF/")) continue
  let content = await readFile(join(root, name))
  if (drawn.test(name)) {
    assert.ok(content.equals(await readFile(new URL(`../src/${name}`, import.meta.url))), `${name} is not the source picture`)
    continue
  }
  if (/\.js(on)?$/.test(name)) {
    content = content.toString().replace(`"versionCode":${version},`, "").replace(/"timeStamp":"[^"]*"/, "")
    if (!spare) content = content.replace(newFeatures.map(feature => `,${JSON.stringify(feature)}`).join(""), "")
  }
  // The minifier picks its one-letter names by how often each letter occurs in the file, the list
  // of features included. Here they are numbered in the order in which they appear.
  if (name === "app.js") {
    const letters = []
    content = content.replace(/(?<![\w$.])[a-z](?![\w$])/g, letter => {
      if (!letters.includes(letter)) letters.push(letter)
      return "$" + letters.indexOf(letter)
    })
  }
  shell.push(`${name} ${sha256(content)}`)
}
assert.equal(sha256(shell.join("\n")), V41_SHELL, `not v41 apart from the page and the version:\n${shell.join("\n")}`)

const code = await readFile(join(root, PAGE))
for (const { name } of newFeatures) assert.equal(code.includes(name), !spare, `${name} in the ${spare ? "spare" : "main"} package`)
const { default: load } = await import(`data:text/javascript;base64,${code.toString("base64")}`)

// Stands in for the Band's own drawing: collects the texts that the packed template shows.
const value = given => typeof given === "function" ? given() : given
globalThis.aiot = {
  __ce__: (tag, { __opts__ }, children = []) => [value(__opts__.value), ...children].flat(Infinity),
  __ci__: ({ __opts__ }, draw) => value(__opts__.shown) ? draw() : [],
  __cf__: ({ __opts__ }, draw) => value(__opts__.exp).__list__.map((item, index) => draw(index, item))
}

// The packed page on a Band whose interconnect has no getReadyState.
function open() {
  const sent = [], timers = [], exported = {}, screen = [], buzzes = []
  const connection = { send({ data }) { sent.push(data) } }
  const modules = {
    "@app-module/system.interconnect": { instance: () => connection },
    "@app-module/system.file": { list() {}, delete() {} },
    ...(!spare && {
      "@app-module/system.brightness": { setKeepScreenOn: ({ keepScreenOn }) => screen.push(keepScreenOn) },
      "@app-module/system.vibrator": { vibrate: ({ mode }) => buzzes.push(mode) }
    })
  }
  const host = {
    setTimeout: run => timers.push(run),
    clearTimeout() {},
    $app_require$: name => {
      assert.ok(modules[name], `the page wants ${name}, which the package does not declare`)
      return modules[name]
    }
  }
  globalThis.$app_require$ = host.$app_require$
  load(host, host, {}, exported)
  const definition = exported.default
  const page = { ...definition, ...JSON.parse(JSON.stringify(definition.private)) }
  page.onReady()
  const receive = message => connection.onmessage({ data: JSON.stringify({ v: 1, src: "ios", ...message }) })
  return {
    connection, page, sent, receive, screen, buzzes,
    texts: () => definition.template(page).flat(Infinity).filter(Boolean),
    wait() { for (const run of timers.splice(0)) run() },
    answers(id) {
      receive({ id, type: "message", topic: "none", body: {} })
      return sent.some(message => message.type === "ack" && message.id === id)
    }
  }
}

const signs = {
  "the phone's connected status": band => band.connection.onopen({}),
  "a message from the phone": band => band.answers("i-0"),
  "the phone's answer to the page": band => {
    const question = band.sent[band.sent.length - 1]
    if (question) band.receive({ id: question.id, type: "ack" })
  }
}
for (const [sign, arrive] of Object.entries(signs)) {
  const band = open()
  for (const id of ["i-1", "i-2"]) {
    assert.ok(band.page.waiting, "the page must wait until the phone is there")
    band.wait()
    const waiting = band.texts()
    assert.ok(waiting.includes(`RPK 0.7.0 (v${version}${spare ? " dự phòng" : ""})`), "the waiting screen names another version")
    assert.ok(waiting.includes(band.page.linkNote), "the waiting screen does not show the signs of the phone")
    arrive(band)
    assert.ok(!band.page.waiting && band.answers(id), `${sign} does not end the waiting screen (${id})`)
    band.connection.onclose({ code: 1000 })
  }
}

const band = open()
assert.deepEqual(band.screen, spare ? [] : [true], "the page must keep the screen lit from its start")
band.connection.onopen({})
const hello = band.sent.find(message => message.topic === "system.hello")
assert.deepEqual([hello.body.hud, hello.body.build], [1, Number(version)], "the phone is told another version")
band.receive(JSON.parse(await readFile(new URL("../test/fixtures/hud-update.json", import.meta.url), "utf8")))
const texts = band.texts()
for (const text of ["180 m", "Nguyễn Thị Minh Khai", "12 phút · 4,8 km", "50", "57", "km/h"]) {
  assert.ok(texts.includes(text), `the packed page does not show ${text}: ${texts}`)
}
assert.deepEqual([band.screen, band.buzzes], spare ? [[], []] : [[true], ["long"]], "lit screen and vibration")
console.log(`v${version}${spare ? " (spare, without lit screen and vibration)" : ""} is v41 apart from the page, its arrows and its functions. ` +
  "It connects, reconnects and shows guidance, speed and limit")
