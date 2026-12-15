#!/usr/bin/env node
import { mkdir, writeFile, readFile, realpath, rm, lstat } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { compile, emitBuild, emitZIP, sdkRoot } from './build.mjs';
const [operation, argument, ...flags] = process.argv.slice(2);
async function main() {
  if (!['create','check','build','pack'].includes(operation)) throw new Error('Usage: space-integration create <directory> [--typescript|--javascript] | check/build/pack [project]');
  if (operation === 'create') {
    if (!argument || flags.length > 1 || flags.some(flag => !['--typescript','--javascript'].includes(flag))) throw new Error('create requires a new directory and optional --typescript or --javascript');
    const target = resolve(argument);
    const parent = await realpath(resolve(target,'..'));
    if (parent !== resolve(target,'..')) throw new Error('Create parent must be canonical, without symlinks');
    if (await lstat(target).catch(error => { if (error.code !== 'ENOENT') throw error; })) throw new Error('Create target already exists');
    const temporary = join(parent,`.space-create-${randomUUID()}`);
    const language = flags[0] === '--javascript' ? 'javascript' : 'typescript';
    const extension = language === 'javascript' ? 'js' : 'ts';
    const sdk = JSON.parse(await readFile(join(sdkRoot,'package.json'),'utf8'));
    try {
      await mkdir(join(temporary,'src'),{ recursive: true });
      await writeFile(join(temporary,'src',`index.${extension}`),await readFile(join(sdkRoot,'templates',language,`index.${extension}`)));
      await writeFile(join(temporary,'package.json'),JSON.stringify({ name: 'example-integration', version: '0.1.0', private: true, type: 'module', dependencies: { [sdk.name]: sdk.version }, spaceIntegration: { displayName: 'Example integration', description: 'Publish using a platform adapter' } },null,2)+'\n');
      await writeFile(join(temporary,'.gitignore'),'node_modules/\ndist/\n*.spaceintegration.zip\n.space-integration.lock/\n');
      const { rename } = await import('node:fs/promises');
      await rename(temporary,target);
    } finally { await rm(temporary,{ recursive: true, force: true }); }
    console.log(`Created ${language} author project. Install the local SDK tarball with npm install --ignore-scripts /absolute/sdk.tgz; no dependencies were installed.`);
    return;
  }
  if (flags.length) throw new Error('Unexpected arguments');
  const requested = resolve(argument ?? '.');
  const root = await realpath(requested);
  if (root !== requested) throw new Error('Project root must be canonical, without symlinks');
  const lock = join(root,'.space-integration.lock');
  try { await mkdir(lock); } catch (error) { if (error.code === 'EEXIST') throw new Error('Author project is busy; existing lock preserved'); throw error; }
  try {
    await writeFile(join(lock,'owner.json'),JSON.stringify({ pid: process.pid, operation }));
    const result = await compile(root, operation !== 'check');
    if (operation === 'build') await emitBuild(root,result.output);
    const archive = operation === 'pack' ? await emitZIP(root,result) : undefined;
    console.log(`${operation}: passed${archive ? `; ${archive}` : ''}`);
  } finally { await rm(lock,{ recursive: true }); }
}
main().catch(error => { console.error(`space-integration: ${error.message}`); process.exitCode = 1; });
