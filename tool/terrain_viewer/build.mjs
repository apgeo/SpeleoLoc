// Builds the terrain page into assets/terrain_viewer/<engine release>/: our
// page with the vendored 3D engine, CesiumJS beside it, and the licences of
// both. The result is committed; `--check` builds it again and compares.
//
// Everything is compiled down to `target`, Cesium's ready-made workers too:
// they ship as ES2022, which iOS 15 cannot parse.
import { build, transform } from 'esbuild';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { gzipSync } from 'node:zlib';

const here = dirname(fileURLToPath(import.meta.url));
const target = ['safari15', 'chrome90'];
const cesium = join(here, 'node_modules/cesium');
const packageOf = (path) => JSON.parse(readFileSync(join(here, 'node_modules', path, 'package.json'), 'utf8'));
const walk = (dir) => readdirSync(dir, { withFileTypes: true, recursive: true })
  .filter((entry) => entry.isFile()).map((entry) => relative(dir, join(entry.parentPath, entry.name)));

// The engine is used as released: nothing changed, nothing added.
const engine = join(here, 'engine');
const release = /^# SilexGIS 3D engine (\S+)/.exec(readFileSync(join(engine, 'RELEASE.md'), 'utf8'))[1];
const sums = new Map(readFileSync(join(engine, 'SHA256SUMS'), 'utf8').trim().split('\n')
  .map((line) => line.split(/\s+\*?/).slice(0, 2).reverse()));
const vendored = walk(join(engine, 'src')).map((name) => `src/${name}`);
for (const name of new Set([...sums.keys(), ...vendored])) {
  const path = join(engine, name);
  const sum = existsSync(path) ? createHash('sha256').update(readFileSync(path)).digest('hex') : 'missing';
  if (sum !== sums.get(name)) throw new Error(`engine/${name} is not the file of release ${release}`);
}

const files = new Map();
const bundle = await build({
  entryPoints: [join(here, 'src/page.ts')], bundle: true, minify: true, format: 'iife', target, write: false, metafile: true,
  outdir: join(here, 'out'), legalComments: 'none', external: ['zlib', 'http', 'https', 'url'],
  loader: { '.png': 'dataurl', '.svg': 'dataurl', '.gif': 'dataurl' },
  define: { CESIUM_BASE_URL: '"../cesium/"' }, logLevel: 'warning',
});
for (const file of bundle.outputFiles) files.set(`page/${relative(join(here, 'out'), file.path)}`, Buffer.from(file.contents));
for (const name of ['index.html', 'start.js']) files.set(`page/${name}`, readFileSync(join(here, 'src', name)));

// Of Cesium's own files only what this scene asks for. Left out: star maps,
// moon and water pictures, icons and the widgets' styles, and the decoders for
// compressed models and pictures, which this app writes none of. The page
// check fails when the page asks for a file that is not there.
const wanted = [/^Workers\/.*\.js$/, /^Assets\/approximateTerrainHeights\.json$/, /^Assets\/IAU2006_XYS\//,
  /^Assets\/Images\/ion-credit\.png$/];
await Promise.all(walk(join(cesium, 'Build/Cesium')).filter((name) => wanted.some((w) => w.test(name))).map(async (name) => {
  let data = readFileSync(join(cesium, 'Build/Cesium', name));
  if (name.endsWith('.js')) {
    data = Buffer.from((await transform(data.toString(), { target, minify: true, format: 'esm', legalComments: 'none' })).code);
  }
  files.set(`cesium/${name}`, data);
}));

files.set('licenses/ENGINE_LICENSE.txt', readFileSync(join(engine, 'LICENSE')));
files.set('licenses/ENGINE_NOTICE.txt', readFileSync(join(engine, 'NOTICE')));
files.set('licenses/CESIUM_LICENSE.md', readFileSync(join(cesium, 'LICENSE.md')));
// CesiumJS lists most of the libraries it brings, but not all.
const plain = (text) => text.toLowerCase().replace(/[^a-z0-9]/g, '');
const listed = plain(files.get('licenses/CESIUM_LICENSE.md').toString());
const bundled = new Set(Object.values(bundle.metafile.outputs).flatMap(({ inputs }) => Object.entries(inputs))
  .filter(([, { bytesInOutput }]) => bytesInOutput > 0)
  .map(([path]) => /.*node_modules\/((?:@[^/]+\/)?[^/]+)/.exec(path)?.[1])
  .filter((name) => name && name !== 'cesium' && !name.startsWith('@cesium/')));
const unlisted = [...bundled].filter((name) => !listed.includes(plain(name.split('/').at(-1)))).sort();
files.set('licenses/OTHER_LICENSES.txt', Buffer.from(unlisted.map((name) => {
  const dir = join(here, 'node_modules', name);
  const licence = readdirSync(dir).find((file) => /^licen[cs]e/i.test(file));
  if (!licence) throw new Error(`${name} is bundled, and says nothing of its licence`);
  return `${name} ${packageOf(name).version}\n\n${readFileSync(join(dir, licence), 'utf8').trim()}\n`;
}).join('\n\n')));
files.set('licenses/VERSIONS.txt', Buffer.from([
  `SilexGIS 3D engine ${release}`,
  `CesiumJS ${packageOf('cesium').version} (@cesium/engine ${packageOf('@cesium/engine').version})`, '',
].join('\n')));

const root = join(here, '../../assets/terrain_viewer');
const out = join(root, release);
const names = [...files.keys()].sort();
if (process.argv.includes('--check')) {
  const held = existsSync(out) ? walk(out) : [];
  const wrong = [...new Set([...names, ...held])]
    .filter((name) => !files.has(name) || !held.includes(name) || !readFileSync(join(out, name)).equals(files.get(name)));
  if (wrong.length) {
    console.error(`assets/terrain_viewer/${release} is not what the sources build; run node build.mjs\n  ${wrong.slice(0, 10).join('\n  ')}`);
    process.exit(1);
  }
  console.log(`assets/terrain_viewer/${release} is up to date`);
} else {
  rmSync(root, { recursive: true, force: true });
  for (const name of names) {
    mkdirSync(dirname(join(out, name)), { recursive: true });
    writeFileSync(join(out, name), files.get(name));
  }
  const sizes = {};
  for (const [name, data] of files) {
    const size = (sizes[name.split('/').slice(0, 2).join('/')] ??= { files: 0, bytes: 0, gzip: 0 });
    size.files++;
    size.bytes += data.length;
    size.gzip += gzipSync(data, { level: 9 }).length;
  }
  console.table(sizes);
  const total = Object.values(sizes).reduce((a, b) => ({ files: a.files + b.files, bytes: a.bytes + b.bytes, gzip: a.gzip + b.gzip }));
  console.log(`${total.files} files, ${(total.bytes / 1e6).toFixed(2)} MB, compressed ${(total.gzip / 1e6).toFixed(2)} MB`);
  console.log(`pubspec.yaml needs:\n${[...new Set(names.map((name) => dirname(name)))].map((d) => `    - assets/terrain_viewer/${release}/${d}/`).join('\n')}`);
}
