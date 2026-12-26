import { mkdtemp, mkdir, writeFile, readFile, rm, rename, lstat, readdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { spawnSync } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { build } from 'esbuild';
import Ajv from 'ajv/dist/2020.js';
import yazl from 'yazl';
import { validateIcon } from './icon.mjs';
import { sources, definition, safeFile, json, sdkName } from './source.mjs';
export const sdkRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const require = createRequire(import.meta.url);
const schema = JSON.parse(await readFile(join(sdkRoot, 'schema/package-v1.schema.json'), 'utf8'));
const validate = new Ajv({ strict: true }).compile(schema);
const digest = bytes => ({ size: bytes.length, sha256: createHash('sha256').update(bytes).digest('hex') });
export async function inspect(root) {
  const manifest = json((await safeFile(root, 'package.json', 65536)).toString('utf8'));
  const files = await sources(root);
  const entries = ['src/index.ts','src/index.js'].filter(path => files.has(path));
  if (entries.length !== 1) throw new Error('Provide exactly one src/index.ts or src/index.js entry');
  const entry = entries[0];
  const extracted = definition(files.get(entry), manifest.version);
  const display = manifest.spaceIntegration;
  if (!display || Object.keys(display).some(key => !['displayName','description','icon'].includes(key))) throw new Error('package.json requires spaceIntegration displayName/description and optional icon');
  const metadata = { packageFormatVersion: 1, ...extracted.declaration, capabilities: extracted.capabilities, ...(extracted.providers ? {providers:extracted.providers} : {}), displayName: display.displayName, description: display.description, entryPoint: 'integration.js', files: { 'integration.js': digest(Buffer.from('pending')) } };
  if (!validate(metadata)) throw new Error(`Invalid package metadata: ${JSON.stringify(validate.errors)}`);
  let icon;
  if (display.icon !== undefined) {
    if (display.icon !== 'icon.png') throw new Error('Icon must be the project root icon.png');
    icon = await safeFile(root, 'icon.png', 262144);
    validateIcon(icon);
  }
  files.get(entry).text = extracted.text;
  return { files, entry, metadata, icon };
}
export async function compile(root, bundle) {
  const input = await inspect(root);
  const mirror = await mkdtemp(join(tmpdir(), 'space-integration-check-'));
  try {
    for (const [path, file] of input.files) {
      await mkdir(dirname(join(mirror, path)), { recursive: true });
      await writeFile(join(mirror, path), file.text);
    }
    const sdk = join(mirror, 'node_modules', sdkName);
    await mkdir(join(sdk,'dist'), { recursive: true });
    for (const file of ['index.d.ts','author.d.ts','protocol.generated.d.ts','host-services.d.ts','service-types.generated.d.ts','providers.d.ts','provider-types.generated.d.ts','sync.d.ts']) await writeFile(join(sdk,'dist',file), await readFile(join(sdkRoot,'dist',file)));
    await writeFile(join(sdk,'package.json'), JSON.stringify({ name: sdkName, type: 'module', exports: { '.': { types: './dist/index.d.ts' } } }));
    await writeFile(join(mirror,'package.json'), '{"private":true,"type":"module"}');
    await writeFile(join(mirror,'tsconfig.json'), JSON.stringify({ compilerOptions: { strict: true, noEmit: true, allowJs: true, checkJs: true, target: 'ES2022', module: 'NodeNext', moduleResolution: 'NodeNext', lib: ['ES2022'], types: [], skipLibCheck: false }, include: ['src/**/*.ts','src/**/*.js'] }));
    const compiler = join(dirname(require.resolve('typescript/package.json')), 'bin/tsc');
    const checked = spawnSync(process.execPath, [compiler, '--project',join(mirror,'tsconfig.json')], { cwd: mirror, encoding: 'utf8', timeout: 30000, maxBuffer: 1048576, env: { PATH: process.env.PATH ?? '/usr/bin:/bin' } });
    if (checked.status !== 0) throw new Error(`Strict type check failed:\n${(checked.stdout || checked.stderr || checked.error?.message || 'Compiler failed').replaceAll(mirror, '<project>')}`);
    if (!bundle) return input;
    const result = await build({ entryPoints: [join(mirror,input.entry)], bundle: true, write: false, platform: 'neutral', minify: true, legalComments: 'inline', format: 'iife', globalName: 'SpaceIntegration', target: 'es2022', logLevel: 'silent', metafile: true, plugins: [{ name: 'sdk-author-only', setup(builder) {
      builder.onResolve({ filter: /^@spacetext\/integration-sdk$/ }, () => ({ path: join(sdkRoot,'dist/index.js') }));
    } }] });
    const script = Buffer.from(result.outputFiles[0].contents);
    if (!script.length || script.length > 1048576 || result.metafile?.outputs && Object.values(result.metafile.outputs).some(output => output.imports.length)) throw new Error('Bundle exceeds supported limits');
    const output = new Map([['integration.js',script]]);
    input.metadata.files = { 'integration.js': digest(script) };
    if (input.icon) { output.set('icon.png', input.icon); input.metadata.files['icon.png'] = digest(input.icon); }
    if (!validate(input.metadata)) throw new Error('Built package metadata is invalid');
    output.set('integration.json',Buffer.from(JSON.stringify(input.metadata,null,2)+'\n'));
    return { ...input, output };
  } finally { await rm(mirror, { recursive: true, force: true, maxRetries: 3 }); }
}
export async function safeOutput(root, name, directory = false) {
  const path = join(root,name);
  const stat = await lstat(path).catch(error => { if (error.code !== 'ENOENT') throw error; });
  if (stat && (stat.isSymbolicLink() || (directory ? !stat.isDirectory() : !stat.isFile()))) throw new Error('Output must be an owned regular file or directory');
  if (stat && directory) for (const entry of await readdir(path, { withFileTypes: true })) if (!entry.isFile() || !['integration.json','integration.js','icon.png'].includes(entry.name)) throw new Error('Existing dist contains unrelated files; choose a dedicated author project');
  return path;
}
export async function emitBuild(root, output) {
  const target = await safeOutput(root, 'dist', true);
  const temporary = join(root,`.space-build-${randomUUID()}`);
  const backup = `${temporary}-old`;
  await mkdir(temporary);
  let moved = false;
  try {
    for (const [name, bytes] of output) await writeFile(join(temporary,name),bytes,{ flag: 'wx' });
    try { await rename(target,backup); moved = true; } catch (error) { if (error.code !== 'ENOENT') throw error; }
    try { await rename(temporary,target); } catch (error) { if (moved) await rename(backup,target); throw error; }
    if (moved) await rm(backup, { recursive: true });
  } finally { await rm(temporary, { recursive: true, force: true }); }
}
export async function emitZIP(root, result) {
  const name = `${result.metadata.id}-${result.metadata.packageVersion}.spaceintegration.zip`;
  const target = await safeOutput(root,name);
  const zip = new yazl.ZipFile();
  const chunks = [];
  const complete = new Promise((resolve,reject) => { zip.outputStream.on('data', chunk => chunks.push(chunk)); zip.outputStream.on('end',resolve); zip.outputStream.on('error',reject); zip.on('error',reject); });
  for (const key of ['integration.json','integration.js','icon.png']) if (result.output.has(key)) zip.addBuffer(result.output.get(key),key,{ mtime: new Date('2000-01-01T00:00:00Z'), mode: 0o100644, forceZip64Format: false, forceDosTimestamp: true });
  zip.end({ forceZip64Format: false });
  await complete;
  const temporary = join(root,`.space-pack-${randomUUID()}`);
  try { await writeFile(temporary,Buffer.concat(chunks),{ flag: 'wx' }); await rename(temporary,target); }
  finally { await rm(temporary,{ force: true }); }
  return name;
}
