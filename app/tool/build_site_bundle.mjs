// Builds the workbench for the web and places it in a built isn-lang.org at /workbench/.
//
//     node tool/build_site_bundle.mjs [--dist <site dist>] [--out <dir>] [--skip-build]
//
// Run from app/. Builds isn_bridge.wasm (respecting CARGO_TARGET_DIR), stages it in web/, runs
// `flutter build web` with base href /workbench/, then copies build/web into <out>/workbench/.
// <out> defaults to <dist>; with --out, <dist> is copied there first, so the site's own dist/ is
// left alone. <dist> defaults to ../../isn-website/dist (ISN_SITE_DIST overrides).
// The workbench's headers are merged into <out>/_headers between marker comments, and any
// redirect of /workbench or /workbench/ is dropped from <out>/_redirects. Nothing is deployed.
import { execSync } from 'node:child_process';
import { cpSync, existsSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { brotliCompressSync, constants, gzipSync } from 'node:zlib';

// Brotli at the quality an edge compresses on the fly, not the slow maximum.
const brotli = (data) => brotliCompressSync(data, { params: { [constants.BROTLI_PARAM_QUALITY]: 5 } });

const APP = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const REPO = resolve(APP, '..');
const BASE = '/workbench/';

const args = process.argv.slice(2);
const option = (name) => {
  const i = args.indexOf(name);
  return i < 0 ? undefined : args[i + 1];
};
const dist = resolve(option('--dist') ?? process.env.ISN_SITE_DIST ?? join(REPO, '..', 'isn-website', 'dist'));
const out = resolve(option('--out') ?? dist);
const skipBuild = args.includes('--skip-build');

// dart and flutter are batch files on Windows, so they run through the shell; no argument has spaces.
const run = (cmd, argv, cwd) => execSync([cmd, ...argv].join(' '), { cwd, stdio: 'inherit' });

if (!skipBuild) {
  run('dart', ['run', 'tool/build_bridge.dart', 'web'], join(REPO, 'packages', 'isn_core'));
  cpSync(join(REPO, 'packages', 'isn_core', 'build', 'isn_bridge.wasm'), join(APP, 'web', 'isn_bridge.wasm'));
  run('flutter', [
    'build', 'web', '--release', `--base-href=${BASE}`, '--no-web-resources-cdn', '--csp',
    '--no-source-maps', '--no-wasm-dry-run',
  ], APP);
}

const web = resolve(option('--web') ?? join(APP, 'build', 'web'));
if (!existsSync(join(web, 'isn_bridge.wasm'))) throw new Error(`${web} has no isn_bridge.wasm`);
if (!readFileSync(join(web, 'index.html'), 'utf8').includes(`<base href="${BASE}">`)) {
  throw new Error(`${web}/index.html was not built with --base-href ${BASE}`);
}
if (!existsSync(join(dist, 'index.html'))) throw new Error(`${dist} is not a built site (run npm run build there)`);

if (out !== dist) {
  rmSync(out, { recursive: true, force: true });
  cpSync(dist, out, { recursive: true });
}
const target = join(out, 'workbench');
rmSync(target, { recursive: true, force: true });
cpSync(web, target, { recursive: true });
for (const stray of ['flutter_service_worker.js', '.last_build_id']) rmSync(join(target, stray), { force: true });

// Start, from the HTML, every fetch the first reading waits for, instead of in the serial order
// Flutter discovers them (engine, then font manifest, then fonts, then theme, then the core's
// module after the first frame). The worker's own fetch of the module then revalidates against
// the HTTP cache. The page also paints the dark theme's ground before Flutter's first frame.
const font = JSON.parse(readFileSync(join(target, 'assets', 'FontManifest.json'), 'utf8'))
  .flatMap((family) => family.fonts.map((f) => `assets/${f.asset}`));
const bundled = ['theme', 'studies'].flatMap((dir) => {
  const at = join(target, 'assets', 'assets', dir);
  return existsSync(at) ? readdirSync(at).map((name) => `assets/assets/${dir}/${name}`) : [];
});
const fetched = ['assets/FontManifest.json', ...font, ...bundled, 'isn_bridge.wasm']
  .filter((href) => existsSync(join(target, href)));
const ground = JSON.parse(readFileSync(join(APP, 'assets', 'theme', 'b-dark.json'), 'utf8')).global.surface.ground;
const head = [
  '  <meta name="color-scheme" content="dark">',
  `  <style>html, body { background: ${ground}; }</style>`,
  '  <link rel="preload" href="flutter_bootstrap.js" as="script">',
  '  <link rel="preload" href="main.dart.js" as="script">',
  '  <script src="preload_engine.js"></script>',
  ...fetched.map((href) => `  <link rel="preload" href="${href}" as="fetch" crossorigin>`),
].join('\n');
const index = join(target, 'index.html');
writeFileSync(index, readFileSync(index, 'utf8').replace('</head>', `${head}\n</head>`));
// Debug symbols for the engine: never fetched by the page.
for (const name of readdirSync(join(target, 'canvaskit'), { recursive: true })) {
  if (String(name).endsWith('.symbols')) rmSync(join(target, 'canvaskit', String(name)));
}

// Cloudflare static assets: `! Header` detaches a header set by an earlier matching rule, so the
// site-wide CSP is replaced, not intersected. The workbench needs wasm compilation, a blob: worker
// (packages/isn_core starts the core's worker from inlined source), Flutter's injected styles,
// and <base href>. Everything stays same-origin.
const CSP = [
  "default-src 'self'",
  "script-src 'self' 'wasm-unsafe-eval'",
  "worker-src 'self' blob:",
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob:",
  "font-src 'self' data:",
  "connect-src 'self'",
  "object-src 'none'",
  "base-uri 'self'",
  "form-action 'none'",
  "frame-ancestors 'none'",
].join('; ');
// Flutter's output names are unhashed (main.dart.js, canvaskit/, assets/), and the engine, the
// app and the bridge must agree, so every file revalidates against its ETag on each visit: a
// repeat visit costs round trips, not bytes, and never mixes builds.
const HEADERS = `# workbench:begin (isn-workbench app/tool/build_site_bundle.mjs)
${BASE}*
  ! Content-Security-Policy
  Content-Security-Policy: ${CSP}
  Cache-Control: public, max-age=0, must-revalidate
# workbench:end
`;
const strip = (text) => text.replace(/# workbench:begin[\s\S]*?# workbench:end\n?/g, '');
const headersFile = join(out, '_headers');
const headers = existsSync(headersFile) ? strip(readFileSync(headersFile, 'utf8')) : '';
writeFileSync(headersFile, `${headers.replace(/\n*$/, '\n\n')}${HEADERS}`);

const redirectsFile = join(out, '_redirects');
if (existsSync(redirectsFile)) {
  const kept = readFileSync(redirectsFile, 'utf8').split('\n')
    .filter((line) => !/^\/workbench\/?(\s|$)/.test(line.trim()));
  writeFileSync(redirectsFile, kept.join('\n'));
}

const files = [];
const walk = (dir) => {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p);
    else files.push(p);
  }
};
walk(target);
const kb = (n) => `${(n / 1024).toFixed(0)} KB`;
let raw = 0, gz = 0, br = 0;
const rows = files.map((f) => {
  const data = readFileSync(f);
  const row = { file: relative(target, f).split(sep).join('/'), raw: data.length, gz: gzipSync(data).length, br: brotli(data).length };
  raw += row.raw; gz += row.gz; br += row.br;
  return row;
}).sort((a, b) => b.raw - a.raw);
console.log(`\nWorkbench at ${relative(process.cwd(), target) || target} (${files.length} files)`);
for (const r of rows.slice(0, 8)) console.log(`  ${r.file.padEnd(40)} ${kb(r.raw).padStart(8)} raw ${kb(r.gz).padStart(8)} gzip ${kb(r.br).padStart(8)} br`);
console.log(`  ${'total'.padEnd(40)} ${kb(raw).padStart(8)} raw ${kb(gz).padStart(8)} gzip ${kb(br).padStart(8)} br`);
