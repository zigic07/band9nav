// Writes the version into a copy of the source, and takes the two new functions out of a spare one.
// Usage: node stamp-band9-source.mjs <source directory> <versionCode> <main|spare>
import { readFile, writeFile } from "node:fs/promises"
import { join } from "node:path"

const [directory, version, kind] = process.argv.slice(2)
if (!/^[0-9]+$/.test(version) || !["main", "spare"].includes(kind)) throw new Error("usage: <source> <versionCode> <main|spare>")
const spare = kind === "spare"

async function stamp(name, changes) {
  const path = join(directory, name)
  let text = await readFile(path, "utf8")
  for (const [from, to] of changes) {
    if (text.split(from).length !== 2) throw new Error(`${name} must contain ${from} once`)
    text = text.replace(from, () => to)
  }
  await writeFile(path, text)
}

await stamp("manifest.json", [
  ['"versionCode": 40', `"versionCode": ${version}`],
  ...(spare ? [[',\n    { "name": "system.brightness" },\n    { "name": "system.vibrator" }', ""]] : [])
])
await stamp("pages/index/index.ux", [
  ["RPK 0.7.0<", `RPK 0.7.0 (v${version}${spare ? " dự phòng" : ""})<`],
  ["this.packageBuild = 40", `this.packageBuild = ${version}`],
  ...(spare ? [
    ['import brightness from "@system.brightness"', "var brightness = null"],
    ['import vibrator from "@system.vibrator"', "var vibrator = null"]
  ] : [])
])
