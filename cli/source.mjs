import { validateProviderDeclarations } from '../dist/providers.js';
import { parse, parseExpression } from '@babel/parser';
import { open, lstat, readdir, realpath } from 'node:fs/promises';
import { constants } from 'node:fs';
import { resolve, relative, dirname, extname, join } from 'node:path';
export const sdkName = '@spacetext/integration-sdk';
export function object(node) {
  if (node?.type !== 'ObjectExpression') throw new Error('Use an inline object literal');
  const result = new Map();
  for (const property of node.properties) {
    if (!['ObjectProperty','ObjectMethod'].includes(property.type) || property.computed || property.kind && property.kind !== 'method') throw new Error('Computed, spread and getter properties are unsupported');
    const key = property.key.type === 'Identifier' ? property.key.name : property.key.type === 'StringLiteral' ? property.key.value : undefined;
    if (!key || result.has(key) || ['__proto__','constructor','prototype'].includes(key)) throw new Error('Duplicate or unsupported object key');
    result.set(key, property);
  }
  return result;
}
export function literal(node) {
  if (['StringLiteral','NumericLiteral','BooleanLiteral'].includes(node?.type)) return node.value;
  if (node?.type === 'NullLiteral') return null;
  if (node?.type === 'ArrayExpression') return node.elements.map(literal);
  const result = Object.create(null);
  for (const [key, property] of object(node)) {
    if (property.type !== 'ObjectProperty') throw new Error('Metadata must contain only literal data');
    result[key] = literal(property.value);
  }
  return result;
}
export function json(text) {
  JSON.parse(text);
  return literal(parseExpression(text));
}
export async function safeFile(root, path, maximum = 1048576) {
  const full = resolve(root, path);
  if (relative(root, full).startsWith('..') || !relative(root, full)) throw new Error('Path escapes project boundary');
  let cursor = root;
  for (const segment of relative(root, full).split('/')) {
    cursor = join(cursor, segment);
    if ((await lstat(cursor)).isSymbolicLink()) throw new Error('Symbolic links are unsupported');
  }
  if (await realpath(full) !== full) throw new Error('Path escapes canonical project boundary');
  const handle = await open(full, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const stat = await handle.stat();
    if (!stat.isFile() || stat.size > maximum) throw new Error('Expected a bounded regular file');
    const buffer = Buffer.alloc(maximum + 1);
    let length = 0;
    while (length < buffer.length) {
      const { bytesRead } = await handle.read(buffer,length,buffer.length - length,length);
      if (!bytesRead) break;
      length += bytesRead;
    }
    if (length > maximum) throw new Error('Expected a bounded regular file');
    return Buffer.from(buffer.subarray(0,length));
  } finally { await handle.close(); }
}
function visit(node, callback) {
  if (!node || typeof node !== 'object') return;
  if (node.type) callback(node);
  for (const [key, value] of Object.entries(node)) {
    if (['loc','comments','tokens','errors'].includes(key)) continue;
    if (Array.isArray(value)) value.forEach(child => visit(child, callback));
    else if (value && typeof value === 'object') visit(value, callback);
  }
}
export async function sources(root) {
  const files = new Map();
  let total = 0;
  async function scan(directory) {
    if ((await lstat(resolve(root, directory))).isSymbolicLink()) throw new Error('Symbolic links are unsupported');
    for (const entry of await readdir(resolve(root, directory), { withFileTypes: true })) {
      const path = join(directory, entry.name);
      if (entry.isSymbolicLink()) throw new Error('Symbolic links are unsupported');
      if (entry.isDirectory()) { await scan(path); continue; }
      if (!/\.(ts|js)$/.test(path) || path.endsWith('.d.ts')) throw new Error('src supports only .ts/.js source files, without declaration overrides');
      const text = (await safeFile(root, path)).toString('utf8');
      total += Buffer.byteLength(text);
      if (files.size >= 128 || total > 1048576) throw new Error('Source limit exceeded');
      const ast = parse(text, { sourceType: 'module', plugins: ['typescript'], createImportExpressions: true });
      if (ast.comments.some(comment => /@ts-(?:no)?check|@ts-ignore|@ts-expect-error|<\s*reference\b/i.test(comment.value))) throw new Error('Type suppression and reference directives are unsupported');
      if (ast.comments.some(comment => /@import\b|\bimport\s*\(/i.test(comment.value.replace(/\\u(?:\{([0-9a-f]+)\}|([0-9a-f]{4}))/gi, (_, wide, short) => String.fromCodePoint(parseInt(wide ?? short, 16)))))) throw new Error('JSDoc import types are unsupported; use SDK TypeScript type imports');
      files.set(path, { text, ast, dependencies: [] });
    }
  }
  await scan('src');
  for (const [path, file] of files) {
    visit(file.ast.program, node => {
      if (node.type === 'ImportExpression' || node.type === 'TSImportType' || node.type === 'TSImportEqualsDeclaration' || node.type === 'TSModuleDeclaration' || node.type === 'MetaProperty' || node.type === 'NewExpression' && node.callee.type === 'Identifier' && node.callee.name === 'Function' || node.type === 'CallExpression' && (node.callee.type === 'Import' || node.callee.type === 'Identifier' && ['require','eval','Function'].includes(node.callee.name))) throw new Error('Dynamic loading, ambient overrides and runtime code generation are unsupported');
      if (['ImportDeclaration','ExportNamedDeclaration','ExportAllDeclaration'].includes(node.type) && node.source) {
        const specifier = node.source.value;
        if (specifier === sdkName) { file.dependencies.push(specifier); return; }
        if (!specifier.startsWith('./') && !specifier.startsWith('../') || specifier.includes('\\')) throw new Error('Dependencies are limited to the SDK and relative src modules; Node and other npm packages are unsupported');
        const target = relative(root, resolve(root, dirname(path), specifier));
        if (!target.startsWith('src/')) throw new Error('Import escapes src boundary');
        const candidates = [target, target.replace(/\.js$/, '.ts'), `${target}.ts`, `${target}.js`, join(target, 'index.ts'), join(target, 'index.js')];
        const found = candidates.find(candidate => files.has(candidate));
        if (!found || !['.ts','.js'].includes(extname(found))) throw new Error('Unresolved relative source dependency');
        file.dependencies.push(found);
      }
    });
  }
  return files;
}
export function definition(file, version) {
  const program = file.ast.program.body;
  const imports = program.filter(node => node.type === 'ImportDeclaration' && node.source.value === sdkName && node.importKind !== 'type');
  const bindings = imports.flatMap(node => node.specifiers.filter(specifier => specifier.type === 'ImportSpecifier' && specifier.imported.name === 'defineIntegration' && specifier.importKind !== 'type').map(specifier => specifier.local.name));
  const defaults = program.filter(node => node.type === 'ExportDefaultDeclaration');
  const call = defaults[0]?.declaration;
  if (bindings.length !== 1 || defaults.length !== 1 || call?.type !== 'CallExpression' || call.callee.type !== 'Identifier' || call.callee.name !== bindings[0] || call.arguments.length !== 1) throw new Error('Use one SDK named import and export default defineIntegration({ declaration: {...}, modules: {...} })');
  let references = 0;
  visit(file.ast.program, node => { if (node.type === 'Identifier' && node.name === bindings[0]) references++; });
  if (references !== (imports.some(node => node.specifiers.some(specifier => specifier.local.name === bindings[0] && specifier.imported?.name === bindings[0])) ? 3 : 2)) throw new Error('SDK binding must be used only in the default definition');
  const fields = object(call.arguments[0]);
  if (![2,3].includes(fields.size) || [...fields.keys()].some(key => !['declaration','modules','providers'].includes(key)) || !fields.has('declaration') || !fields.has('modules')) throw new Error('Definition requires declaration and modules');
  const node = fields.get('declaration').value;
  const declaration = literal(node);
  if (Object.keys(declaration).some(key => !['id','packageVersion','mappingVersion','hostAPIVersion','contentTypes','authentication','networkOrigins','configuration','account'].includes(key))) throw new Error('Unknown declaration field');
  if (declaration.hostAPIVersion !== undefined && declaration.hostAPIVersion !== '1') throw new Error('Unsupported host API version');
  const modules = object(fields.get('modules').value);
  if (!modules.size || [...modules.keys()].some(key => !['create','publish','sync','import'].includes(key))) throw new Error('Implement at least one supported module');
  for (const module of modules.values()) {
    const stages = object(module.value);
    if (stages.size !== 3 || ['prepare','apply','verify'].some(key => !stages.has(key))) throw new Error('Each module requires prepare, apply and verify');
    for (const stage of stages.values()) if (stage.type !== 'ObjectMethod' && !['FunctionExpression','ArrowFunctionExpression'].includes(stage.value?.type)) throw new Error('Stages must be inline functions');
  }
  validateProviderDeclarations(declaration);
  const providerCapabilities = [];
  if (fields.has('providers')) {
    const providers = object(fields.get('providers').value);
    const methods = {configuration:'validate',account:'resolve',locations:'query',remote:'read'};
    if (!providers.size) throw new Error('Implement at least one provider or omit providers');
    for (const [key, property] of providers) {
      if (!Object.hasOwn(methods,key)) throw new Error('Unknown provider');
      const implementation = object(property.value);
      const method = methods[key];
      const value = implementation.get(method);
      if (implementation.size !== 1 || !value || value.type !== 'ObjectMethod' && !['FunctionExpression','ArrowFunctionExpression'].includes(value.value?.type)) throw new Error('Provider requires one inline method');
      if (key === 'account' && (declaration.authentication !== 'host-account' || !declaration.account)) throw new Error('Account provider requires an account declaration');
      if (key === 'locations' && !declaration.configuration?.fields.some(field=>field.kind === 'location')) throw new Error('Locations provider requires a location field');
      providerCapabilities.push(`${key}.${method}`);
    }
  }
  const injected = { ...declaration, packageVersion: version, hostAPIVersion: '1' };
  return { ...(providerCapabilities.length ? { providers:providerCapabilities } : {}), declaration: injected, capabilities: [...modules.keys()], text: file.text.slice(0, node.start) + JSON.stringify(injected) + file.text.slice(node.end) };
}
