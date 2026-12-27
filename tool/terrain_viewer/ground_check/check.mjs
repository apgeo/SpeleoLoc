// Reads converted areas the way CesiumJS does and compares them with what
// CesiumJS works out itself. See README.md.
//
//   node check.mjs <folder written by convert_areas.dart> [--self-test]
import {
  AttributeCompression, BoundingSphere, Cartesian3, CesiumTerrainProvider, Ellipsoid,
  EllipsoidalOccluder,
} from 'cesium';
import { readFileSync, readdirSync } from 'node:fs';
import { createServer } from 'node:http';
import { join } from 'node:path';
import { gunzipSync, gzipSync } from 'node:zlib';

const folder = process.argv[2];
const selfTest = process.argv.includes('--self-test');
if (!folder) throw new Error('usage: node check.mjs <folder> [--self-test]');
const { invented, areas } = JSON.parse(readFileSync(join(folder, 'areas.json')));

const FULL = 32767, STEPS = 64;
/** The finest level of a square's own ground, and of the finer ground of a part of it. */
const USUAL = 13, FINEST = 15;
const wgs84 = Ellipsoid.WGS84;
const rad = Math.PI / 180;

// ---- the invented ground, the same formula as test/support/invented_ground.dart

const MERCATOR_LIMIT = 85.0511287798066 * rad;
function inventedHeight(sourceZoom, lon, lat) {
  const phi = Math.min(MERCATOR_LIMIT, Math.max(-MERCATOR_LIMIT, lat));
  let height = 1200;
  for (let k = 1; 2 ** k <= 16 * 2 ** sourceZoom; k++) {
    const waves = 2 ** k;
    height += Math.min(300, 800000 / waves) * Math.sin(waves * lon + 1.7 * k) * Math.cos(waves * phi + 0.9 * k);
  }
  return height;
}

// ---- failures: counted by kind, the first of each shown

const failures = new Map();
function expect(ok, kind, detail) {
  if (ok) return;
  const known = failures.get(kind);
  if (known) known.count++;
  else failures.set(kind, { count: 1, first: detail() });
}
const worst = {};
const note = (name, value) => (worst[name] = Math.max(worst[name] ?? 0, value));

// ---- the tiles, through Cesium's own provider

const files = new Map(); // "area/z/x/y", rows from the south
for (const area of areas) {
  const root = join(folder, area, 'ground');
  for (const z of readdirSync(root)) {
    for (const x of readdirSync(join(root, z))) {
      for (const name of readdirSync(join(root, z, x))) {
        files.set(`${area}/${z}/${x}/${name.replace('.terrain', '')}`, readFileSync(join(root, z, x, name)));
      }
    }
  }
}

const server = createServer((request, response) => {
  const path = new URL(request.url, 'http://localhost').pathname.slice(1);
  if (path.endsWith('/layer.json')) {
    const area = path.split('/')[0];
    const available = Array.from({ length: FINEST + 1 }, () => []);
    for (const key of files.keys()) {
      const [owner, z, x, y] = key.split('/');
      if (owner === area) available[z].push({ startX: +x, startY: +y, endX: +x, endY: +y });
    }
    response.setHeader('content-type', 'application/json');
    response.end(JSON.stringify({
      tilejson: '2.1.0', format: 'quantized-mesh-1.0', version: '1', scheme: 'tms', projection: 'EPSG:4326',
      tiles: ['{z}/{x}/{y}.terrain'], extensions: ['octvertexnormals'], available,
    }));
    return;
  }
  const data = files.get(path.replace('.terrain', ''));
  response.statusCode = data ? 200 : 404;
  if (data) response.setHeader('content-encoding', 'gzip');
  response.end(data);
});
await new Promise((ready) => server.listen(0, '127.0.0.1', ready));
const base = `http://127.0.0.1:${server.address().port}`;

const providers = new Map();
for (const area of areas) {
  providers.set(area, await CesiumTerrainProvider.fromUrl(`${base}/${area}`, { requestVertexNormals: true }));
}

/** Cesium's decoded tile, with each vertex's place, height and normal. */
async function read(key) {
  const [area, z, x, y] = key.split('/').map((part, i) => (i ? +part : part));
  const provider = providers.get(area);
  const fromNorth = 2 ** z - 1 - y;
  const data = await provider.requestTileGeometry(x, fromNorth, z);
  const { west, south, width, height } = provider.tilingScheme.tileXYToRectangle(x, fromNorth, z);
  const packed = data._quantizedVertices, n = packed.length / 3;
  const low = data._minimumHeight, high = data._maximumHeight;
  const vertices = [];
  for (let i = 0; i < n; i++) {
    const u = packed[i], v = packed[n + i];
    const lon = west + (u / FULL) * width, lat = south + (v / FULL) * height;
    const h = low + (packed[2 * n + i] / FULL) * (high - low);
    vertices.push({
      col: Math.round((u / FULL) * STEPS), row: Math.round((v / FULL) * STEPS), u, v, lon, lat, h,
      position: Cartesian3.fromRadians(lon, lat, h),
      packedNormal: [data._encodedNormals[2 * i], data._encodedNormals[2 * i + 1]],
      normal: AttributeCompression.octDecode(data._encodedNormals[2 * i], data._encodedNormals[2 * i + 1], new Cartesian3()),
    });
  }
  return {
    key, area, z, x, y, data, vertices, west, south, width, height,
    quantum: (high - low) / FULL,
    maximumError: provider.getLevelMaximumGeometricError(z),
    rectangle: provider.tilingScheme.tileXYToRectangle(x, fromNorth, z),
  };
}

// ---- one tile

const random = (() => {
  let seed = 7;
  return () => (seed = (seed * 16807) % 2147483647) / 2147483647;
})();

function checkHeader(tile) {
  const { key, z, data, vertices, width } = tile;
  const positions = vertices.map((v) => v.position);
  // What rounding places and heights to 15 bits can move a vertex by.
  const slack = (width * 6378137) / FULL + tile.quantum + 0.01;
  const sphere = BoundingSphere.fromPoints(positions);
  const centre = Cartesian3.distance(sphere.center, data._boundingSphere.center);
  const radius = Math.abs(sphere.radius - data._boundingSphere.radius);
  note('sphere centre off, m', centre);
  note('sphere radius off, m', radius);
  // Among a few points the choice between two equal spheres can fall either
  // way, so the centre has a little more room.
  const choice = sphere.radius / 1000;
  expect(centre < 5 * slack + choice && radius < 5 * slack, 'sphere differs from Cesium\'s',
    () => `${key}: centre ${centre} m, radius ${radius} m`);
  for (const p of positions) {
    const out = Cartesian3.distance(p, data._boundingSphere.center) - data._boundingSphere.radius;
    expect(out < slack, 'vertex outside the sphere', () => `${key}: ${out} m`);
  }

  const written = data._horizonOcclusionPoint;
  const own = new EllipsoidalOccluder(wgs84).computeHorizonCullingPoint(sphere.center, positions);
  if (own) {
    const off = Cartesian3.distance(own, written);
    note('horizon point off, m', off * 6378137);
    // The further out the point, the more it moves with its tile's corners.
    expect(off * 6378137 < (6 * slack + choice) * Cartesian3.magnitudeSquared(own), 'horizon point differs from Cesium\'s', () => `${key}: ${off * 6378137} m`);
  } else {
    note('widest level without a horizon point', z);
    expect(Cartesian3.magnitude(written) > 1e5, 'no far horizon point on a wide tile', () => key);
  }
  // The point's purpose, from places near and far: while any vertex can be
  // seen, it must be seen too. Half the world has no such point; the one far
  // out above its middle does this only for ground at sea level.
  for (let i = 0; i < 12; i++) {
    const from = vertices[Math.floor(random() * vertices.length)];
    const spread = 10 ** (random() * 3.5 - 2);
    const camera = Cartesian3.fromRadians(from.lon + (random() - 0.5) * spread,
      Math.max(-1.5, Math.min(1.5, from.lat + (random() - 0.5) * spread)), 10 ** (3.5 + random() * 3));
    const occluder = new EllipsoidalOccluder(wgs84, camera);
    const visible = (v) => occluder.isPointVisible(own ? v.position : Cartesian3.fromRadians(v.lon, v.lat, 0));
    if (vertices.some((v) => v.h > 0 && visible(v))) {
      expect(occluder.isScaledSpacePointVisible(written), 'hidden though in sight', () => key);
    }
  }
  const heights = vertices.map((v) => v.h);
  expect(data._minimumHeight <= Math.min(...heights) + 1e-3 && data._maximumHeight >= Math.max(...heights) - 1e-3
    && (tile.quantum === 0 || (Math.min(...heights) === data._minimumHeight && Math.max(...heights) === data._maximumHeight)),
  'height range is not that of the vertices', () => key);
}

function checkMesh(tile) {
  const { key, data, vertices } = tile;
  const indices = data._indices;
  let covered = 0;
  for (let i = 0; i < indices.length; i += 3) {
    const [a, b, c] = [vertices[indices[i]], vertices[indices[i + 1]], vertices[indices[i + 2]]];
    const twice = (b.u - a.u) * (c.v - a.v) - (c.u - a.u) * (b.v - a.v);
    expect(twice > 0, 'triangle turned the wrong way', () => key);
    covered += twice / 2;
  }
  expect(covered === FULL * FULL, 'mesh does not cover the tile once', () => `${key}: ${covered / FULL / FULL}`);
  for (const [edge, on] of Object.entries({
    _westIndices: (v) => v.u === 0, _southIndices: (v) => v.v === 0,
    _eastIndices: (v) => v.u === FULL, _northIndices: (v) => v.v === FULL,
  })) {
    const listed = [...data[edge]].sort((a, b) => a - b);
    const real = vertices.flatMap((v, i) => (on(v) ? [i] : []));
    expect(listed.length === real.length && listed.every((v, i) => v === real[i]), 'edge list wrong', () => `${key} ${edge}`);
  }
}

/** The most that reading between two pixels can miss the invented ground by. */
function readingError(sourceZoom) {
  let error = 0;
  for (let k = 1; 2 ** k <= 16 * 2 ** sourceZoom; k++) {
    const perPixel = (2 * Math.PI * 2 ** k) / (512 * 2 ** sourceZoom);
    error += (2 * Math.min(300, 800000 / 2 ** k) * perPixel ** 2) / 8;
  }
  return error;
}

const degreesBetween = (a, b) => Cartesian3.angleBetween(a, b) / rad;

function checkInvented(tile) {
  const { key, z, data, vertices, width, rectangle } = tile;
  const zoom = Math.max(0, z - 1), step = width / STEPS;
  const ground = (lon, lat) => inventedHeight(zoom, lon, lat);
  const slack = readingError(zoom) + tile.quantum + 0.01;
  for (const v of vertices) {
    // The exact place of the mesh point, not the rounded one.
    const lon = tile.west + v.col * step, lat = tile.south + v.row * step;
    // The last row of height pixels ends half a pixel before the map does.
    if (Math.abs(lat) > MERCATOR_LIMIT - (2 * Math.PI) / (512 * 2 ** zoom)) continue;
    const off = Math.abs(v.h - ground(lon, lat));
    note(`vertex height off, level ${String(z).padStart(2)}, m`, off);
    expect(off < slack, 'vertex height wrong', () => `${key}: ${off} m`);

    // Towards the poles the height tiles end, and one step east shrinks to
    // centimetres, over which the slope says nothing.
    if (Math.abs(lat) + step > MERCATOR_LIMIT) continue;
    const at = (dx, dy) => Cartesian3.fromRadians(lon + dx, lat + dy, ground(lon + dx, lat + dy));
    const east = Cartesian3.subtract(at(step, 0), at(-step, 0), new Cartesian3());
    const north = Cartesian3.subtract(at(0, step), at(0, -step), new Cartesian3());
    const normal = Cartesian3.normalize(Cartesian3.cross(east, north, new Cartesian3()), new Cartesian3());
    const angle = degreesBetween(normal, v.normal);
    note(`normal off, level ${String(z).padStart(2)}, degrees`, angle);
    expect(angle < 1.5, 'normal wrong', () => `${key}: ${angle}°`);
  }
  if (z >= 9) {
    const allowed = tile.maximumError / 4 + slack;
    for (let i = 0; i < 40; i++) {
      // On a mesh point: there the simplification promises its bound.
      const lon = tile.west + Math.floor(random() * (STEPS + 1)) * step;
      const lat = tile.south + Math.floor(random() * (STEPS + 1)) * step;
      const off = Math.abs(data.interpolateHeight(rectangle, lon, lat) - ground(lon, lat));
      note('surface off, share of what the level allows', off / allowed);
      // Errors add up over nested triangles, so the bound is not exact.
      expect(off < 2 * allowed, 'surface too far from the ground', () => `${key}: ${off} m of ${allowed} m`);
    }
  }
}

// ---- neighbours

/** Height along an edge at a step that has no vertex. */
function along(edge, at) {
  const after = edge.findIndex((v) => v.at >= at), b = edge[after];
  if (b.at === at) return b.h;
  const a = edge[after - 1];
  return a.h + ((b.h - a.h) * (at - a.at)) / (b.at - a.at);
}

function checkSharedEdge(first, second, eastward) {
  const edge = (tile, value) => tile.vertices
    .filter((v) => (eastward ? v.col : v.row) === value)
    .map((v) => ({ ...v, at: eastward ? v.row : v.col }))
    .sort((a, b) => a.at - b.at);
  const a = edge(first, STEPS), b = edge(second, 0);
  const where = () => `${first.key} – ${second.key}`;
  const slack = first.quantum + second.quantum + 1e-3;
  let shared = 0;
  for (const v of a) {
    const w = b.find((other) => other.at === v.at);
    if (!w) continue;
    shared++;
    note('shared vertex apart, m', Math.abs(v.h - w.h));
    expect(Math.abs(v.h - w.h) <= slack, 'shared vertex at two heights', () => `${where()}: ${v.h - w.h} m`);
    // Directions and not bytes: along 180° W and 180° E, which are one line,
    // the coding has two names for the same direction.
    expect(degreesBetween(v.normal, w.normal) < 1, 'shared vertex with two normals', where);
  }
  expect(shared >= 2, 'edge without shared corners', where);
  const skirt = Math.min(first.maximumError, second.maximumError) * 5;
  for (let at = 0; at <= STEPS; at++) {
    const gap = Math.abs(along(a, at) - along(b, at));
    note('crack between neighbours, share of the skirt', gap / skirt);
    expect(gap < skirt / 4, 'crack the skirt may not cover', () => `${where()}: ${gap} m of ${skirt} m`);
  }
}

/**
 * Each side of a tile of finer ground against the usual ground beyond it: what
 * is drawn along the border of the part, and inside it while finer tiles are
 * still coming. The two come from heights of different zooms, so they differ;
 * the skirt under the higher one must reach the lower one.
 */
function checkSeams(tile, tiles) {
  const down = tile.z - USUAL, across = 2 ** down;
  for (const [eastward, value, dx, dy] of [
    [true, 0, -1, 0], [true, STEPS, 1, 0], [false, 0, 0, -1], [false, STEPS, 0, 1],
  ]) {
    const x = Math.floor((tile.x + dx) / across), y = Math.floor((tile.y + dy) / across);
    // Between fine tiles inside one coarse tile there is no coarse edge.
    if (x === Math.floor(tile.x / across) && y === Math.floor(tile.y / across)) continue;
    const beyond = areas.map((area) => tiles.get(`${area}/${USUAL}/${x}/${y}`)).find((other) => other);
    if (!beyond) continue;
    seams++;
    const edge = (from, on) => from.vertices
      .filter((v) => (eastward ? v.col : v.row) === on)
      .map((v) => ({ ...v, at: eastward ? v.row : v.col }))
      .sort((a, b) => a.at - b.at);
    const fine = edge(tile, value), coarse = edge(beyond, STEPS - value);
    const first = (eastward ? tile.y : tile.x) % across;
    for (let at = 0; at <= STEPS; at++) {
      const gap = along(fine, at) - along(coarse, (first * STEPS + at) / across);
      const skirt = 5 * (gap > 0 ? tile : beyond).maximumError;
      note(`finer ground above the usual at its edge, level ${tile.z}, m`, gap);
      note(`finer ground below the usual at its edge, level ${tile.z}, m`, -gap);
      note(`seam of finer ground, level ${tile.z}, share of the skirt`, Math.abs(gap) / skirt);
      expect(Math.abs(gap) < skirt, 'seam the skirt does not cover',
        () => `${tile.key} – ${beyond.key}: ${gap} m of ${skirt} m`);
    }
  }
}
let seams = 0;

// ---- all of it

async function checkAll() {
  const tiles = new Map();
  for (const key of files.keys()) {
    const tile = await read(key);
    tiles.set(key, tile);
    checkHeader(tile);
    checkMesh(tile);
    if (invented) checkInvented(tile);
  }
  let within = 0, across = 0, copies = 0;
  for (const tile of tiles.values()) {
    const { area, z, x, y } = tile;
    if (z > USUAL) checkSeams(tile, tiles);
    for (const other of areas) {
      if (other > area && files.has(`${other}/${z}/${x}/${y}`)) {
        copies++;
        expect(files.get(tile.key).equals(files.get(`${other}/${z}/${x}/${y}`)), 'two areas made one tile differently',
          () => `${tile.key} in ${other}`);
      }
      const east = tiles.get(`${other}/${z}/${(x + 1) % 2 ** (z + 1)}/${y}`);
      const north = tiles.get(`${other}/${z}/${x}/${y + 1}`);
      for (const [neighbour, eastward] of [[east, true], [north, false]]) {
        if (!neighbour) continue;
        checkSharedEdge(tile, neighbour, eastward);
        if (other === area) within++;
        else if (z > 11) across++;
      }
    }
  }
  return { tiles: tiles.size, within, across, copies, seams };
}

/** Damages one tile in several ways; each must be noticed. */
async function checkTheChecks() {
  const key = [...files.keys()].find((k) => k.includes('/13/'));
  const good = files.get(key);
  const n = gunzipSync(good).readUInt32LE(88);
  const damages = {
    'sphere too small': ['vertex outside the sphere', (b) => b.writeDoubleLE(b.readDoubleLE(56) * 0.8, 56)],
    'sphere moved': ['sphere differs from Cesium\'s', (b) => b.writeDoubleLE(b.readDoubleLE(32) + 50, 32)],
    'horizon point 200 m too low': ['horizon point differs from Cesium\'s', (b) => {
      for (const at of [64, 72, 80]) b.writeDoubleLE(b.readDoubleLE(at) * (1 - 200 / 6378137), at);
    }],
    'horizon point at the centre': ['hidden though in sight', (b) => b.fill(0, 64, 88)],
    'height range 20 m too high': ['vertex height wrong', (b) => b.writeFloatLE(b.readFloatLE(28) + 20, 28)],
    'normals upside down': ['normal wrong', (b) => {
      for (let i = b.length - 2 * n; i < b.length; i++) b[i] = 255 - b[i];
    }],
    'a triangle turned': ['triangle turned the wrong way', (b) => {
      // The first triangle is always 0 1 2, coded 0 0 0; 0 2 1 cannot be
      // coded, so swap its last two vertices instead.
      const u = 92, swap = (at) => {
        const d = (i) => { const c = b.readUInt16LE(at + 2 * i); return (c >> 1) ^ -(c & 1); };
        const [v0, d1, d2, d3] = [d(0), d(1), d(2), d(3)];
        const v1 = v0 + d1, v2 = v1 + d2, v3 = v2 + d3;
        const put = (i, v) => b.writeUInt16LE(((v << 1) ^ (v >> 31)) & 0xffff, at + 2 * i);
        put(1, v2 - v0); put(2, v1 - v2); put(3, v3 - v1);
      };
      swap(u); swap(u + 2 * n); swap(u + 4 * n);
    }],
  };
  let missed = 0;
  for (const [damage, [kind, apply]] of Object.entries(damages)) {
    const raw = Buffer.from(gunzipSync(good));
    apply(raw);
    files.set(key, gzipSync(raw));
    failures.clear();
    const tile = await read(key);
    checkHeader(tile);
    checkMesh(tile);
    if (invented) checkInvented(tile);
    const noticed = failures.has(kind);
    if (!noticed) missed++;
    console.log(`${noticed ? 'noticed' : 'MISSED '}  ${damage}`);
  }
  files.set(key, good);
  return missed + await checkTheSeamCheck();
}

/** Lifts one tile at the border of finer ground, where there is some. */
async function checkTheSeamCheck() {
  const tiles = new Map();
  for (const key of files.keys()) if (+key.split('/')[1] >= USUAL) tiles.set(key, await read(key));
  let fine;
  for (const tile of tiles.values()) {
    if (tile.z !== FINEST) continue;
    const before = seams;
    checkSeams(tile, tiles);
    if (seams > before) { fine = tile; break; }
  }
  if (!fine) return 0;
  for (const v of fine.vertices) v.h += 25;
  failures.clear();
  checkSeams(fine, tiles);
  const noticed = failures.has('seam the skirt does not cover');
  console.log(`${noticed ? 'noticed' : 'MISSED '}  finer ground 25 m too high`);
  return noticed ? 0 : 1;
}

let failed;
if (selfTest) {
  if (!invented) throw new Error('the self-test needs invented ground');
  failed = (await checkTheChecks()) > 0;
} else {
  const counts = await checkAll();
  console.log(`${counts.tiles} tiles in ${areas.length} area(s); ${counts.within} shared edges within an area, `
    + `${counts.across} across areas below level 11, ${counts.copies} tiles made twice, ${counts.seams} edges of finer ground against the usual`);
  console.log(`${invented ? 'invented ground, heights compared' : 'real ground, no heights to compare'}`);
  for (const name of Object.keys(worst).sort()) console.log(`  most: ${name}: ${worst[name].toPrecision(3)}`);
  for (const [kind, { count, first }] of failures) console.log(`FAILED ${kind}: ${count} times, first ${first}`);
  failed = failures.size > 0;
  console.log(failed ? 'FAILED' : 'all checks passed');
}
server.close();
server.closeAllConnections();
process.exitCode = failed ? 1 : 0;
