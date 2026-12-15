import { build } from 'esbuild';
await build({ entryPoints: ['examples/runtime-reference.mjs'], bundle: true, format: 'iife', globalName: 'SDKReference', platform: 'neutral', target: 'es2022', outfile: 'dist/reference.iife.js', legalComments: 'none' });
