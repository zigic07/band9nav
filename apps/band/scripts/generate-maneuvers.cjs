// Optional offline artwork regeneration. Normal builds use the checked-in PNGs.
// Each arrow fills a 38 px square in the middle of a 44x56 picture, white on the dark turn panel.
const sources = {
  // drawing, and the part of its view box that holds the glyph
  straight: ['material-icons/straight.svg', '8.4 3.4 7.2 17.6'],
  left: ['material-icons/turn_left.svg', '3.4 6.4 13.6 13.6'],
  right: ['material-icons/turn_right.svg', '7 6.4 13.6 13.6'],
  uTurn: ['material-icons/u_turn_left.svg', '3.4 3 14.6 18'],
  arrive: ['material-icons/place.svg', '4 2 16 20'],
  roundabout: ['mapbox-directions/roundabout.svg', '2.1 3.1 13.9 13.9'],
  'roundabout-straight': ['mapbox-directions/roundabout_straight.svg', '5.5 1.5 9 16'],
  'roundabout-left': ['mapbox-directions/roundabout_left.svg', '1.5 5.5 16 12'],
  'roundabout-right': ['mapbox-directions/roundabout_right.svg', '2.5 5.5 16 12']
}

function glyphOf(svg, viewBox, color, stroke) {
  const [, , width, height] = viewBox.split(' ').map(Number)
  const scale = 38 / Math.max(width, height)
  const size = [width * scale, height * scale]
  const outline = stroke ? ` stroke="${color}" stroke-width="${stroke}" stroke-linejoin="round"` : ''
  const body = svg.replace(/^[\s\S]*?<svg[^>]*>/, '').replaceAll('#000000', color)
  return { size, svg: `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${viewBox}" width="${size[0]}" height="${size[1]}" fill="${color}"${outline}>${body}` }
}

async function drawManeuvers({ createCanvas, loadImage, read, write }) {
  const draw = async (name, source, exit) => {
    const [file, viewBox] = sources[source]
    // The Mapbox lines are thin. A stroke of their own colour brings them near the Material arrows.
    // Around an exit number they stay thin and turn blue, so that the white number stands out.
    const stroke = exit ? 0.2 : file.startsWith('mapbox') ? 0.8 : 0
    const glyph = glyphOf(await read(file), viewBox, exit ? '#63b3ff' : '#ffffff', stroke)
    const canvas = createCanvas(44, 56), context = canvas.getContext('2d')
    context.drawImage(await loadImage(glyph.svg), (44 - glyph.size[0]) / 2, (56 - glyph.size[1]) / 2, ...glyph.size)
    if (exit) {
      context.fillStyle = '#ffffff'
      context.font = `bold ${exit > 9 ? 15 : 19}px sans-serif`
      context.textAlign = 'center'
      context.textBaseline = 'middle'
      context.fillText(String(exit), 22, 29)
    }
    await write(`maneuver-${name}.png`, canvas)
  }
  for (const source of Object.keys(sources)) await draw(source, source)
  for (let exit = 1; exit <= 12; exit++) await draw(`roundabout-${exit}`, 'roundabout', exit)
  await write('marker-disc.png', drawMarker(createCanvas(42, 42)))
}

// The rider's place: a white disc with a blue arrow that points up, as the map turns below it.
function drawMarker(canvas) {
  const context = canvas.getContext('2d')
  const disc = (radius, color) => {
    context.fillStyle = color
    context.beginPath()
    context.arc(21, 21, radius, 0, 2 * Math.PI)
    context.fill()
  }
  disc(20.5, '#8a94a3')
  disc(19, '#ffffff')
  context.fillStyle = '#1464d2'
  context.beginPath()
  for (const [x, y] of [[21, 7], [31.5, 32], [21, 27.5], [10.5, 32]]) context.lineTo(x, y)
  context.closePath()
  context.fill()
  return canvas
}

module.exports = { drawManeuvers }

if (require.main === module) {
  const { createCanvas, loadImage } = require('@napi-rs/canvas')
  const { readFile, writeFile } = require('node:fs/promises')
  const { resolve } = require('node:path')
  drawManeuvers({
    createCanvas,
    loadImage: svg => loadImage(Buffer.from(svg)),
    read: file => readFile(resolve(__dirname, '../vendor', file), 'utf8'),
    write: (name, canvas) => writeFile(resolve(__dirname, '../src/common', name), canvas.toBuffer('image/png'))
  }).catch(error => { console.error(error); process.exitCode = 1 })
}
