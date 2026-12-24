// Offline only. Run from the simulator checkout with the ProcThreeTree path.
import { execFileSync } from 'node:child_process'
import { copyFileSync, mkdirSync, mkdtempSync, writeFileSync, unlinkSync, rmdirSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { tmpdir } from 'node:os'
import { pathToFileURL } from 'node:url'

const source = resolve(process.argv[2])
const version = 'ffd1b960b3c9f81afe7bac006042e3b5f5ddf658'
if (execFileSync('git', ['rev-parse', 'HEAD'], { cwd: source, encoding: 'utf8' }).trim() !== version)
  throw Error('Expected ProcThreeTree ' + version)
const { createTree, createMeshLOD } = await import(pathToFileURL(join(source, 'src/index.js')))
const { grassGeometry } = await import(pathToFileURL(join(source, 'src/grass.js')))

function bytes(array) {
  return Buffer.from(array.buffer, array.byteOffset, array.byteLength).toString('base64')
}

function surface(g, map) {
  const { position, normal, uv, color } = g.attributes
  const indices = Uint32Array.from(g.index.array)
  // Godot front faces are clockwise. Both engines use Y up.
  for (let i = 0; i < indices.length; i += 3) {
    const first = indices[i]
    indices[i] = indices[i + 2]
    indices[i + 2] = first
  }
  const result = {
    positions: bytes(position.array), normals: bytes(normal.array),
    colors: bytes(color.array), indices: bytes(indices),
  }
  if (map) {
    result.uv = bytes(uv.array)
    result.size = map.width
    result.pixels = bytes(map.data)
  }
  return result
}

const models = {}
for (const [name, species, seed, detail, diameter] of [
  ['spruce', 'Blue Spruce', 371, 0.009, 1.66],
  ['pine', 'Scots Pine', 805, 0.012, 1.66],
  ['birch', 'Silver Birch', 210, 0.012, 1.28],
  ['oak', 'English Oak', 539, 0.009, 1.66],
  ['hazel', 'Common Hazel', 714, 0.006, 1.32],
  ['rose', 'Dog Rose', 137, 0.007, 1.68],
]) {
  const tree = createTree({ species, seed, resolution: 256 })
  const lod = createMeshLOD(tree, detail)
  // Earth scales the template by (height * spread, height, height * spread).
  const { min, max } = tree.bounds
  const width = Math.max(max.x - min.x, max.z - min.z) / diameter
  models[name] = lod.children.map(({ geometry, material }) => {
    geometry.scale(1 / width, 1 / max.y, 1 / width)
    geometry.translate(0, -0.016, 0)
    return surface(geometry, material.map.image)
  })
}
for (const [preset, seed, height, bend] of [
  ['meadow', 9884, 0.94, 0.36], ['woodland', 9885, 0.68, 0.81],
  ['prairie', 2501, 1.16, 0.42],
]) {
  const grass = grassGeometry({ preset, seed, size: 3, density: 8, width: 0.04,
    patchiness: 0.32, quality: 'mobile', height, bend })
  grass.scale(1.38, 1, 1.38)
  grass.translate(0, -0.085, 0)
  models[preset] = [surface(grass)]
}

const output = 'assets/earth/treegen'
mkdirSync(output, { recursive: true })
copyFileSync(join(source, 'LICENSE'), join(output, 'LICENSE.txt'))
const folder = mkdtempSync(join(tmpdir(), 'earth-treegen-'))
const file = join(folder, 'models.json')
try {
  writeFileSync(file, JSON.stringify(models))
  execFileSync(process.env.GODOT_BIN, ['--headless', '--path', '.', '--script',
    'res://tools/treegen/pack.gd', '--', file], { stdio: 'inherit' })
  execFileSync(process.env.GODOT_BIN, ['--path', '.', '--rendering-driver', 'opengl3',
    '--audio-driver', 'Dummy', '--resolution', '128x128', '--script',
    'res://tools/treegen/atlas.gd'], { stdio: 'inherit', windowsHide: true })
} finally {
  unlinkSync(file)
  rmdirSync(folder)
}
