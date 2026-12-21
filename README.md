# Space Text Integration SDK

A private preview of the protocol and authoring tools for Space Text integrations. The package is not published, has no public license, remains `private: true`, and `make release` intentionally fails. Treat the interfaces as candidate contracts, not a stable public API.

## Overview

The SDK contains four parts:

- JSON Schema definitions for protocol, package, and provider contracts
- generated TypeScript and Swift validators for those contracts
- a TS/JS `defineIntegration` author entry point
- restricted packaging and author CLI tools

Space Text remains the trusted host. It owns native UI, accounts, credentials, network permission, content storage, scheduling, state, and persistence. Integration packages declare their contract and implement the platform mapping in TypeScript or JavaScript.

Integration authors need TypeScript or JavaScript only. SDK maintenance and complete verification also require Node.js 22 or later, npm, and Swift 6. The Swift host consumes fixed source directly and does not require Node.

## Maintenance quick start

```sh
make install
make help
make dev
make lint
make build
make test
make pack
make release-check
```

`make build` generates committed TypeScript and Swift validation sources. `make pack` builds local artifacts. `make release-check` validates code, generated artifacts, both-language contracts, and a real package consumer; it does not publish. The package has no install lifecycle scripts and does not load integration modules while being installed.

## Author quick start

Build the SDK tarball locally, install that exact file, then create and package an integration:

```sh
npm install --ignore-scripts /absolute/path/spacetext-integration-sdk-0.0.0-preview.1.tgz
./node_modules/.bin/space-integration create my-integration --typescript
cd my-integration
npm install --ignore-scripts /absolute/path/spacetext-integration-sdk-0.0.0-preview.1.tgz
./node_modules/.bin/space-integration check
./node_modules/.bin/space-integration build
./node_modules/.bin/space-integration pack
```

Use `--javascript` instead of `--typescript` for a JavaScript project. The template is intentionally non-writing; replace its platform logic with real `prepare`, `apply`, and `verify` implementations.

Each entry point contains a declaration and the capability modules that it actually supports. Omit unsupported modules instead of adding empty shells; the package capability set is derived from those real modules.

## Documentation

| Document | Use it for |
| --- | --- |
| [Developer guide](docs/developer-guide.md) | Protocol, runtime services, packaging, verification, and security details |
| [Official integrations](docs/official-integrations.md) | Bundled Feishu and Google reference packages and their limits |
| [Single-target example](examples/single-target.mjs) | A complete one-way `prepare`, `apply`, and `verify` flow |
| [TypeScript template](templates/typescript/index.ts) | The starting point for a new integration |
| [Protocol schema](schema/protocol-v1.schema.json) | The source of truth for wire contracts |
| [Package schema](schema/package-v1.schema.json) | The source of truth for package metadata |

The official packages are Feishu Docs, Google Drive files, and Google Docs. Space Text bundles them as built-in platform support; third-party packages still require explicit installation.

## Security boundary

Integration packages do not receive raw credentials, arbitrary file access, DOM access, native UI control, or unrestricted network access. The host validates every request, grants bounded capabilities, records writes, and distinguishes confirmed, not-written, and unknown results.

Schema validity and local tests do not prove authorization or successful behavior on a real platform. See the developer guide for the complete trust model and verification limits.
