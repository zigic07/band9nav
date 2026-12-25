import { readFile } from "node:fs/promises"

const ux = await readFile(new URL("../../src/pages/index/index.ux", import.meta.url), "utf8")
const template = ux.match(/<template>([\s\S]*?)<\/template>/)[1]
const css = ux.match(/<style>([\s\S]*?)<\/style>/)[1]

function declarations(text) {
  return Object.fromEntries(text.split(";").map(part => part.split(":")).filter(pair => pair.length === 2)
    .map(([name, value]) => [name.trim(), value.trim()]))
}

const rules = {}
for (const [, selectors, body] of css.matchAll(/([^{}]+)\{([^}]*)\}/g)) {
  for (const selector of selectors.split(",")) Object.assign(rules[selector.trim()] ||= {}, declarations(body))
}

function parse() {
  const root = { tag: "root", attributes: {}, children: [] }
  const open = [root]
  for (const [token, close, tag, attributes, selfClosing] of
    template.matchAll(/<(\/?)([a-z-]+)((?:\s+[@a-z-]+="[^"]*")*)\s*(\/?)>|[^<]+/g)) {
    const parent = open[open.length - 1]
    if (!tag) {
      if (token.trim()) parent.text = token.trim()
    } else if (close) {
      if (open.pop().tag !== tag) throw new Error(`the template closes ${tag} out of order`)
    } else {
      const node = { tag, children: [], attributes: Object.fromEntries(
        [...attributes.matchAll(/([@a-z-]+)="([^"]*)"/g)].map(([, name, value]) => [name, value])) }
      parent.children.push(node)
      if (!selfClosing) open.push(node)
    }
  }
  if (open.length !== 1) throw new Error("the template leaves an element open")
  return root.children
}

const nodes = parse()

function evaluate(text, page, item) {
  if (text === undefined) return undefined
  const run = code => new Function("page", "$item", `with (page) { return (${code}) }`)(page, item)
  const whole = text.match(/^\{\{([\s\S]*?)\}\}$/)
  return whole ? run(whole[1]) : text.replace(/\{\{([\s\S]*?)\}\}/g, (_, code) => run(code))
}

function px(value) { return value === undefined ? undefined : Number.parseFloat(value) }

// What the page shows in its present state: every element whose `if` holds, in drawing order, with
// its styles and, where the page places it itself, its box on the 192x490 screen.
export function screen(page) {
  const shown = []
  const visit = (node, parent, item) => {
    if (node.attributes.if !== undefined && !evaluate(node.attributes.if, page, item)) return
    const name = evaluate(node.attributes.class, page, item)
    const style = { ...Object.assign({}, ...name.split(/\s+/).map(part => rules[`.${part}`] || {})),
      ...declarations(String(evaluate(node.attributes.style, page, item) ?? "")) }
    const element = { tag: node.tag, name, style, parent, source: evaluate(node.attributes.src, page, item),
      text: node.text === undefined ? undefined : String(evaluate(node.text, page, item)) }
    if (style.position === "absolute") {
      const origin = parent?.box || { left: 0, top: 0 }
      element.box = { left: origin.left + px(style.left), top: origin.top + px(style.top), width: px(style.width), height: px(style.height) }
    } else if (!parent) element.box = { left: 0, top: 0, width: px(style.width), height: px(style.height) }
    else if (parent.box && !["text", "image"].includes(node.tag)) element.box = { ...parent.box }
    shown.push(element)
    for (const child of node.children) {
      if (child.attributes.for === undefined) visit(child, element)
      else for (const each of evaluate(child.attributes.for, page)) visit(child, element, each)
    }
  }
  for (const node of nodes) visit(node, null)
  return shown
}

export function find(page, name) { return screen(page).filter(element => element.name.split(/\s+/).includes(name)) }

// The texts on the screen, in drawing order, without the empty ones.
export function texts(page) { return screen(page).map(element => element.text).filter(Boolean) }

// Band 9's screen is a 192x490 capsule: two half circles of radius 96 around (96,96) and (96,394).
export function insideCapsule(x, y, margin = 0) {
  const nearest = Math.min(394, Math.max(96, y))
  return Math.hypot(x - 96, y - nearest) <= 96 - margin
}
