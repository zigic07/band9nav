// Checks an unpacked Band 9 package before anybody installs it: everything but the page must be
// what v41 had, the package that stayed open on a real Band 9 (ADR 0026), and the packed page
// must leave its waiting screen on each sign of the phone.
// Usage: node check-band9-rpk.mjs <unpacked rpk directory> <versionCode>
import assert from "node:assert/strict"
import { createHash } from "node:crypto"
import { readdir, readFile } from "node:fs/promises"
import { join, resolve } from "node:path"

const V41_SHELL = "89d85096153ea017a234a858d645aa70d5b00bad62db30c0aaff7cd22d2dd2d2"
const PAGE = "pages/index/index.js"
const root = resolve(process.argv[2])
const version = process.argv[3]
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
const shell = []
for (const name of names) {
  if (name === PAGE || name.startsWith("META-INF/")) continue
  let content = await readFile(join(root, name))
  if (/\.js(on)?$/.test(name)) {
    content = content.toString().replace(`"versionCode":${version},`, "").replace(/"timeStamp":"[^"]*"/, "")
  }
  shell.push(`${name} ${sha256(content)}`)
}
assert.equal(sha256(shell.join("\n")), V41_SHELL, `not v41 apart from the page and the version:\n${shell.join("\n")}`)

const code = await readFile(join(root, PAGE))
assert.ok(code.includes(`"RPK 0.7.0 (v${version} TK1)"`), "the waiting screen names another version")
const { default: load } = await import(`data:text/javascript;base64,${code.toString("base64")}`)

// The packed page on a Band whose interconnect has no getReadyState.
function open() {
  const sent = [], timers = [], exported = {}
  const connection = { send({ data }) { sent.push(data) } }
  const modules = {
    "@app-module/system.interconnect": { instance: () => connection },
    "@app-module/system.file": { list() {}, delete() {} }
  }
  const host = { setTimeout: run => timers.push(run), clearTimeout() {}, $app_require$: name => modules[name] }
  globalThis.$app_require$ = host.$app_require$
  load(host, host, {}, exported)
  const definition = exported.default
  assert.match(String(definition.template), /linkNote/, "the waiting screen does not show the signs of the phone")
  const page = { ...definition, ...JSON.parse(JSON.stringify(definition.private)) }
  page.onReady()
  const receive = message => connection.onmessage({ data: JSON.stringify({ v: 1, src: "ios", ...message }) })
  return {
    connection, page, sent, receive,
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
    arrive(band)
    assert.ok(!band.page.waiting && band.answers(id), `${sign} does not end the waiting screen (${id})`)
    band.connection.onclose({ code: 1000 })
  }
}
console.log(`v${version} is v41 apart from the page, which connects and reconnects on each sign of the phone`)
