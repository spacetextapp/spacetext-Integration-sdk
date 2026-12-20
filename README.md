# Integration SDK internal preview

This package is the private protocol preview for Space Text integrations. It is not published, has no public license, remains `private: true` in `package.json`, and `make release` always fails. Do not treat these candidate interfaces as a stable public API.

Integration authors need only a TS/JS tool chain. SDK maintenance and complete verification require Node.js 22 or later, npm, and Swift 6. The Swift host consumes fixed source directly and does not require Node, npm, or the generator. The package can live in any directory and does not read parent-repository source. Use `make install` to install locked dependencies, then use `make help`, `make dev`, `make lint`, `make build`, `make test`, `make pack`, and `make release-check`. `pack` builds local artifacts. `release-check` validates code, generated artifacts, both-language contracts, and a real package consumer; it does not publish. The package has no install lifecycle scripts and does not load integration modules during installation.

## Single protocol source of truth

`schema/protocol-v1.schema.json` uses JSON Schema 2020-12. Security-relevant structures are closed; unknown fields, versions, and result values are rejected. Identities are strings and can preserve platform IDs beyond JavaScript's safe integer range. Envelopes carry host and protocol versions, call/task/operation/integration/package identities, phase, deadline, cancellation reference, and bounded capability references. `x-wireLimits` is the shared transport limit: UTF-8 frames are at most 65536 bytes and containers nest at most 16 levels. String lengths count Unicode scalars. Unpaired UTF-16 surrogates in keys and values are rejected; replacing them with U+FFFD cannot mask the difference.

`make build` generates TypeScript types, byte limits, and per-field Swift validators from the schema. Swift limits frame size and validates raw UTF-8 before JSON parsing for phase and service `Data` entry points. It exposes only validated JSON and has no second set of handwritten Codable models. The generator supports only the subset used by the current schema and fails on unknown constraints. Generated files are committed. `make lint` checks drift, TypeScript types, and JavaScript syntax.

Node development tools import `parseEnvelope(json)` from `@spacetext/integration-sdk/protocol-node`; the result is a phase-discriminated union. Validate before crossing a boundary. TypeScript declarations do not replace runtime checks. Swift consumers import `IntegrationProtocol` from the `IntegrationProtocol` package product and call `ValidatedEnvelope(data:)`. Swift tools version is 6 and the minimum deployment declaration is macOS 13. Do not copy generated source or add a JSON Schema runtime dependency.

The sync phase also provides `parseSyncPrepareRequest`, `parseSyncPrepareResponse`, `parseSyncApplyRequest`, `parseSyncApplyResponse`, `parseSyncVerifyRequest`, and `parseSyncVerifyResponse`. These entry points perform strict UTF-8, frame-byte, and closed-structure validation before checking cross-field relationships. Validation covers paired local and remote baselines, analysis and plan identity consistency, the relationship among plan proposals, writes, children, and effects, unique child and slot IDs, predecessor ordering, apply/plan agreement, exact predecessor receipts, receipt-derived identity and versions, unique write bindings, verify facts, and send-parameter digest consistency. Response parsers may accept the corresponding request to additionally check envelope correlation, analysis and plan echo, result types, and verify binding inheritance.

## One author entry point

`examples/single-target.mjs` is a complete one-way assembly example. Authors submit a declaration and implemented `create`, `publish`, `sync`, or `import` modules through `defineIntegration({ declaration, modules })`. Every write module has `prepare`, `apply`, and `verify`; omit an unimplemented module instead of adding an empty shell. Capabilities are generated from the modules that actually exist.

Modules accept only three own enumerable function data properties on plain objects or objects without a prototype. Inherited methods and getters are rejected. After validation, functions are captured and frozen so validation and capture cannot drift. The host loads modules in a controlled build or execution environment; this entry point is not an untrusted-package installation validator.

The author entry point depends only on pure JavaScript. It does not import Ajv, Node, Buffer, URL, or JSON modules. The second module argument is a finite `HostServices` object containing `http`, `content`, and `checkCancelled`. SDK internals reuse the runtime Promise/Data bridge. Authors do not construct envelopes, Base64, or chunks and do not access Node, DOM, Swift, or raw credentials. Platform conditional writes, idempotency, and receipt interpretation remain the adapter's responsibility. The example performs a fixed-snapshot precheck and returns no-change, blocked, or plan; applies an approved plan; then reports the original operation and current target state. A later remote change preserves historical success, marks current state changed, and does not resend the original write.

Two-way sync authors can use three pure-data helpers:

- `createSyncPlanProposal(request, details)` copies plan context, analysis identity, and resolution metadata from a confirmed materialize request. The author supplies the local candidate, prepared content, digest, losses, and optional `write` or `children`; the helper validates remote effects but does not assign a native `childID`.
- `createSyncChildReceipt(request, httpResult, outcome)` validates the complete apply request and constructs a claimed receipt only from the host `http` result's `writeBinding`. A missing binding before sending returns an unclaimed `not-written` result with a reason.
- `createSyncVerifyResult(request, observation)` validates the complete verify request, accepts only child facts from that request and current plan, and accepts only real write bindings present in the request.

The helpers do not prove authorization. The host continues to validate plan digests, accounts, targets, deadlines, and persistence.

Plans fix a content snapshot and optional account, target, integration and package versions, mapping version, remote precondition, material policy, material handles, and actual destinations. Receipts distinguish `confirmed`, `not-written`, and `unknown`. This package checks structure. The host execution layer independently validates identity correlation, plan digests, authorization consistency, deadline and cancellation, resource permissions, network restrictions, idempotency, and persistence. A `reviewGrantID` string or schema-valid object is not proof of authorization and cannot advance a successful baseline.

This package provides no UI, navigation, arbitrary path reading, raw credentials, or install scripts. Restricted services are host execution capabilities. The host independently decides content references, phases, accounts, destinations, request purpose, and budgets. Product semantics for create, publish, sync, and import are not inferred from one read method. There is no real network access and no user-data write in this package's own tests.

## Official integration preview

`official/feishu-docs`, `official/google-drive`, and `official/google-docs` are the official reference integrations at `0.0.2-preview.1`. They cover Feishu Docs two-way sync, Google Drive native-file two-way sync, and Google Docs one-way publish. They use host-managed platform authentication, PKCE S256, destination validation, location queries, remote reads, and real sync helpers. Space Text bundles these official packages; third-party integrations remain explicit installations. See [docs/official-integrations.md](docs/official-integrations.md).

## Restricted host services

`content.readRange(reference, offset, length)` returns bytes and total length; one block carries at most 32768 raw bytes. `read(reference)` assembles blocks, and `readText(reference)` strictly decodes UTF-8. `save(bytesOrText, revision, { source }?)` hides chunk upload and commit, returning an immutable host content reference. `prepare` saves transformed content. `verify` must pass the third `source` argument to reference the temporary response actually read in that phase; the host explicitly approves that read-only observation. The HTTP method does not grant qualification, and sources, prepared handles, or cross-phase handles cannot impersonate remote snapshots. The host records response digests and ranges and does not store credentials or diagnostics. The adapter owns byte mapping; source content does not overwrite it. The protocol hard limit for one content object is 1 MiB; the host may inject lower persistent content, staging, cumulative-byte, and deadline budgets. 32768 is a block limit, not a whole-file limit.

`http({ url, method, headers?, body? })` accepts an optional content-reference body. A response distinguishes `result`, `sendState`, optional `httpStatus`, bounded non-secret `headers`, and a temporary `body` reference. Read it with `content.read` or `readText`; persist it with `save` when needed. The host decides account, credential injection, allowed endpoints, methods, and purpose. HTTP 200 does not automatically create a success receipt, and GET does not automatically receive a no-side-effect guarantee. Apply bodies may reference only approved prepared content or approved resources. `checkCancelled()` checks only the current phase.

Phases and services share one schema source. Parse them with `parseEnvelope`, `parseHostServiceRequest`, and `parseHostServiceResponse`; Swift counterparts are `ValidatedEnvelope`, `ValidatedHostServiceRequest`, and `ValidatedHostServiceResponse`. Phase, service, and provider frames reject one another. Services do not trust script-reported task, account, grant, path, or deadline fields. Base64 uses the RFC 4648 alphabet, padding, and zero pad bits. The host re-authorizes for each persistent phase and revalidates every asynchronous return and content commit. Cancellation, disconnect, and expiry release unfinished staging and temporary responses. Unknown writes recover only through independent verification.

## Verification and limits

`fixtures/contract.json`, `fixtures/host-services.json`, and `fixtures/wire-bytes.json` are shared positive and negative wire fixtures for phases, services, and raw bytes. Node tests and a real `swiftc` compile-and-run check the same inputs. Additional one-way platform simulation tests cover fixed snapshots, side-effect-free prechecks, unknown-write verification, later edits, and no-change/conflict states. `make test` requires `make build` first. Protocol verification does not equal real-platform or production-host acceptance.

This SDK uses JSON Schema 2020-12 with cached compiled Ajv validators. Type generation uses `json-schema-to-typescript`. Swift gets directly generated protocol validation rather than a general schema engine. New schema keywords require generator and both-language counterexamples first. Every accepted constraint and relevant combination must be enforced. The current generator rejects enum and string-length combinations on one branch, so conjunctions cannot be missed by branch selection. Cross-language JSON parsers may differ in escape tolerance; contract counterexamples must cover unpaired high and low surrogates and a valid pair. Invalid UTF-16 does not enter type validation or identity comparison.

Internal runtime probes are explicitly enabled with `make test-runtime ENGINE=/absolute/path/to/probe`. `make build` uses locked esbuild to generate `dist/reference.iife.js`, whose `SDKReference.run()` executes precheck, unknown-write, verification, and later-edit scenarios. Default tests execute the real bundle in Node `vm` with URL and Buffer environment capabilities removed. This does not replace a real runtime. Without `ENGINE`, the result reports `not-requested`. Probe CLI arguments and output are internal verification conventions. Check process identity, exit status, complete expected data, recovery flags, and the binary/bundle digests recorded in `.build/runtime-report.json`. The package does not hard-code or read parent-repository paths.

`make consumer-check` builds, packs, installs the resulting tarball with `npm install --ignore-scripts` in a repository-external temporary directory, then compiles and runs versioned TypeScript and JavaScript consumers. Consumers cover valid wire frames, unknown fields, unpaired high and low surrogates, and a valid pair. `.build/consumer-report.json` records package version, tarball SHA256, and actual step exit codes; the temporary directory is then removed. `release-check` includes the same steps.

`make dev`, `install`, `build`, `pack`, `consumer-check`, `release-check`, `test-runtime`, and related author commands share `.build/artifacts.lock`. Internal steps are serial and never acquire the lock recursively. Lock conflicts fail explicitly and preserve the existing lock. Each subcommand creates an independent process group, forwards SIGINT/SIGTERM, waits for graceful exit, and uses SIGKILL only after a bounded grace period. It confirms process-group exit before releasing the lock; when confirmation is impossible, the lock is preserved. `make lock-check` exercises watch exclusion, failure, signal release, child process shutdown, and post-release quiescence. External runtime CLIs receive only `PATH=/usr/bin:/bin`; they do not inherit HOME, tokens, or caller environment. Failure paths also produce evidence in an isolated temporary directory.

`authentication: 'none'` declares no account provider and no account step. Requests and plans omit `accountID`; anonymous or placeholder accounts are not created. Connected accounts preserve real account references, and a present account field must be a nonempty string. The host validates account presence and binding against the authentication declaration.

`make swift-check` builds the Swift package, then copies only `Package.swift` and `swift/` to a repository-external SDK copy without Node artifacts. A separate Swift package depends on that copy, imports `IntegrationProtocol`, and validates every valid and invalid fixture. Swift subprocesses receive only fixed PATH and temporary HOME. Consumers are under `tests/swift-consumer/`, and evidence is in `.build/swift-consumer-report.json`. `release-check` includes this check. Node coordinates maintenance checks, but the Swift package and host build do not run Node.

A plan's `preparedContent` is a required fixed content handle. Direct file reuse can reuse the `snapshot`; transformed content is first saved by the host under another handle. `apply` reads approved prepared material and does not re-transform or treat a plan ID as a storage index. `verify` may return an actual `remoteSnapshot`. The example creates a distinct read-back handle for simulated remote content. Structural validity, a historical success, or current-target similarity does not prove authorization or permit a dual baseline; the host must validate the exact plan, account, target, real readable snapshot, and local-save condition. The SDK example uses a mock platform and does not represent real-platform acceptance.

If an intent was saved but its receipt was lost, a `verify` request may omit `receipt`. The adapter queries the actual operation by the original `operationID`; it does not invent a reconciliation token or reapply. With a receipt, it checks the original operation identity. Without a readable snapshot, it omits `remoteSnapshot` explicitly.

## Author CLI and local ZIPs

The preview tool `space-integration create/check/build/pack` ships in the SDK npm tarball produced by `make pack`. The package remains private and has no public registry or publication flow. The CLI requires Node.js 22 or later. Maintainers build the SDK tarball with `make pack`; authors install that exact local file:

```sh
npm install --ignore-scripts /absolute/path/spacetext-integration-sdk-0.0.0-preview.1.tgz
./node_modules/.bin/space-integration create my-integration --typescript
cd my-integration
npm install --ignore-scripts /absolute/path/spacetext-integration-sdk-0.0.0-preview.1.tgz
./node_modules/.bin/space-integration check
./node_modules/.bin/space-integration build
./node_modules/.bin/space-integration pack
```

JavaScript authors replace `--typescript` with `--javascript`. `create` creates a new directory only, does not access the network, install dependencies, or execute scripts, and rejects an existing directory. Paths must be real canonical paths without symbolic links. On macOS temporary directories, resolve the canonical path with `pwd -P` first. `check/build/pack [project]` defaults to the current directory, does not read author `tsconfig`, does not run npm scripts, and does not load or execute author modules. Type checking and packaging do not prove successful integration execution or host authorization.

Templates implement `publish` only. Without a configured platform adapter, `prepare` blocks, `apply` explicitly does not write, and `verify` remains unknown. Empty `sync` or `import` shells are not generated. Authors replace method bodies with platform logic while preserving the three phases. The entry point is exactly `src/index.ts` or `src/index.js`, never both. It must import `defineIntegration` from the real SDK and export `defineIntegration({ declaration: { ... }, modules: { ... } })`. Declaration, modules, and phases must be inline literals; phases use methods or inline functions. Computed keys, spread, getters, duplicate keys, variable indirection, dynamic metadata, explicit `eval`, `Function(...)`, and `new Function(...)` are rejected. Static analysis and type checking cannot prove absence of every dynamic construct and do not replace host sandboxing. Module capabilities come only from actual module keys.

`package.json` `version` is the sole package-version source. Display metadata belongs in `spaceIntegration: { displayName, description, icon? }`; optional icons may be only project-root `icon.png`. Authors declare maintainer ID, mapping version, content types, authentication, and network origins. The builder injects package version and fixed `hostAPIVersion: '1'`. Older direct SDK usage can pass both explicitly; runtime still requires complete versions. CLI builds always use `package.json` version.

The first release permits the SDK pure author entry point and relative TS/JS modules under `src/`. Arbitrary npm packages, Node/native APIs, DOM, dynamic import/require, triple-slash directives, JSDoc import type references, declaration-file overrides, and type suppression directives are not supported. Source is limited to 128 files and 1 MiB total. Symbolic links, out-of-bounds paths, unresolved dependencies, and unusual files including FIFOs are rejected. Reads use nonblocking opens and regular-file checks, enforce byte limits during actual reads, and cannot read beyond the limit if a file grows after the check. The tool reads and validates the restricted source closure before copying it to a safe temporary directory for fixed strict/noEmit/allowJs/checkJs type checking without Node or DOM types. It does not read author extends or plugins. Third-party platform logic belongs in `src` and uses restricted host services. This is not a general Node bundler.

`build` generates standalone `dist/integration.js` as a neutral IIFE with entry `SpaceIntegration.default`, plus `dist/integration.json` and an optional icon. Scripts contain no CLI, Ajv, Node, or minifier. Minification removes temporary path comments and preserves inline `@license`, `@preserve`, and `/*!` legal notices. Authors own license compliance for source and platform adapters; the private SDK preview grants no public license. The bundle is at most 1 MiB. PNG validation follows W3C PNG Third Edition chunk ordering, validates length and CRC before decode, requires one IHDR, contiguous IDAT, correct palette/transparency ordering, and one IEND, rejects duplicate headers and animation, computes exact inflation bounds for static or Adam7 passes, limits `inflateSync` output, verifies decoded dimensions, and accepts decodable static PNGs from 1 to 1024 pixels and at most 256 KiB. The output directory contains only these package-owned files.

`pack` rechecks and creates `<id>-<version>.spaceintegration.zip` from the current in-memory build, never an old dist. The archive root contains only `integration.json`, `integration.js`, and optional `icon.png` in fixed order, time, and permissions, with no source, dependencies, hooks, or install scripts. `schema/package-v1.schema.json` is the metadata source. `packageFormatVersion` is 1, `entryPoint` is `integration.js`, and `files` records actual byte lengths and SHA256 digests. JSON is not self-summarizing. Digests prove content identity, not publisher identity or behavioral safety.

`build` and `pack` generate complete new results before replacing old artifacts and preserve old dist/ZIP on failure. Project `.space-integration.lock` prevents concurrent artifact mutation; abnormal exits require confirming the owner has ended before manual lock cleanup. SDK maintenance commands use separate `.build/artifacts.lock`.

Maintainers can run `make author-create PROJECT=/absolute/new/project LANGUAGE=--javascript` and `make author-check/author-build/author-pack PROJECT=/absolute/project`. `make author-pack` creates author ZIPs; `make pack` creates the SDK tarball. `make author-test` builds under the SDK lock, installs only production dependencies outside the repository, and validates the full TS/JS chain, deterministic ZIP bytes, strict counterexamples, and no top-level side effects. The CLI does not publish, install, or launch Space Text. Manual installation remains an independent host action.

`make test-swift` runs the existing Swift protocol fixture entry separately. It remains useful when a Node red test prevents `make test` from collecting Swift results. `make test` preserves its complete existing execution order.

Frames accept strict UTF-8 and JSON syntax only. UTF-16/32, a frame-leading BOM, raw NUL, invalid encodings, and object/array trailing commas are rejected. Valid escapes inside JSON strings still follow schema validation. Node protocol entry accepts `Uint8Array` directly; string conversion must not replace invalid bytes. Content BOM, NUL, and Unicode semantics are not frame limits and remain subject to the content codec.

## Standard configuration and independent queries

A fixed-target minimum publish needs no configuration or providers, and the original template remains unchanged. To add a native configuration form, account identity, location list, or independent read, extend the same `defineIntegration` entry point with the required declaration and real methods:

```ts
export default defineIntegration({
  declaration: {
    id: 'example.documents', mappingVersion: '1', contentTypes: ['text/plain'],
    authentication: 'none', networkOrigins: [],
    configuration: { fields: [
      { id: 'folder', role: 'location', kind: 'location', label: 'Folder', required: true },
    ] },
  },
  providers: {
    locations: {
      async query(request, services) {
        await services.checkCancelled();
        return { items: [{ id: 'root', name: 'Root', expandable: false, selectable: true }] };
      },
    },
  },
  modules: {
    publish: {
      async prepare() { return { status: 'blocked', code: 'unsupported', reason: 'Configure a platform adapter' }; },
      async apply(request) { return { status: 'not-written', operationID: request.operationID, reason: 'Not configured' }; },
      async verify() { return { originalOperation: 'unknown', currentTarget: 'unknown' }; },
    },
  },
});
```

Field kinds are `text`, `url`, `choice`, `boolean`, and `location`. Common fields have stable `id`, `role`, `label`, `required`, and optional `dependsOn`. Roles are `title`, `location`, `mode`, `resource-policy`, `alias`, and `extension`; the host maps them to native semantics and does not accept layout, controls, routing, or callbacks. A choice requires nonempty options with unique values, and its default must be one of them. Boolean defaults are booleans; text, URL, and choice defaults are strings; location has no default. A URL default must be HTTPS, within a declared origin, and free of credentials, query, and fragment. Dependencies must exist and be acyclic. There are at most 32 fields. Secrets are not ordinary configuration fields.

| Optional method | Main input | Result |
| --- | --- | --- |
| `configuration.validate` | `{ fieldID, value }` values from `payload.values`, plus optional accountID | `{ errors: [{ fieldID, code, message }] }`; codes are required, invalid, unavailable, permission-denied |
| `account.resolve` | host-bound accountID and declared methodID | `{ status: 'connected', subjectID, displayName }` or unavailable |
| `locations.query` | declared location fieldID, current values, optional accountID/search/parentID/cursor | `{ items, nextCursor? }`; items include id, name, expandable, selectable, and optional description/unavailableReason |
| `remote.read` | fixed targetID, values, optional accountID/expectedRevision | `{ status: 'snapshot', remoteID, revision, content }` or unavailable |

Unavailable reasons are exactly `not-found`, `permission-denied`, `authentication-required`, `unsupported`, and `changed`. A location page has at most 100 items; field errors and values have at most 32 items. Strings, cursors, and account references have schema limits. Provider input includes complete request context; provider output contains only business payload. Service parameters reuse `HostServices`, so authors do not build wire responses.

`remote.read` must return the request `targetID` unchanged. Its content revision must equal the returned revision. When `expectedRevision` is supplied, it must match, otherwise the result is `changed`. The SDK captures the original target ID and expected revision before calling the author method, so a mutated request cannot change identity constraints. The author result is serialized into a JSON plain-data snapshot under strict UTF-8 and the 64 KiB frame limit. Structure, identity, and final return use the same snapshot; original objects and getters are not retained. Actual `toJSON` output must satisfy target and version constraints. `remote.read` creates no write receipt, adds no sync/import capability, and does not submit a dual baseline.

Provider methods capture only own enumerable function data properties. Getters, inherited methods, and extra methods are rejected. Configuration and account declarations are deep frozen, so later external mutation cannot change captured method permissions. The CLI records actual methods as ZIP metadata `providers`; runtime records `providerCapabilities` separately from write `capabilities`. Without providers, minimal packages and runtime objects have no provider inventory. CLI static checking still does not execute author code, and TS and JS receive the same protocol.

Queries use independent `parseProviderRequest` and `parseProviderResponse` Node entry points and Swift `ValidatedProviderRequest` and `ValidatedProviderResponse`. Phase, service, and provider frames reject one another. Requests and responses bind protocol version, host API version, request ID, generation, installation ID and generation, integration ID, package version, and provider. Requests also carry deadline, cancellation ID, capability references, and payload. The trusted host validates installation identity and generation, actual package digest, account, request generation, deadline, and authorization scope. Script-reported fields or schema validity do not prove authorization. A late response cannot overwrite newer configuration; account or dependency changes require the host to invalidate old candidates.

Independent read content must correspond to this host's actual read-only observation. Existing host services authorize write-phase scope only. Transport, scheduling, lifecycle, and content-save authorization for provider queries require native wiring. Do not disguise a query as prepare/verify to obtain permission. SDK simulation, generation checks, and package consumer checks do not make these features production-host or real-platform capabilities.

### Host-managed authentication declarations

`authentication: 'none'` declares no account and cannot implement `account.resolve`. A `host-account` integration may add `account: { methods: [...] }`, with unique method IDs and at most eight methods. Existing host-account declarations may omit new account fields; omission does not grant new authentication capability.

A bearer-token method is exactly `{ id, kind: 'bearer-token', label }`. An OAuth2 method includes ID, kind, label, authorization endpoint, token endpoint, optional refresh endpoint, scopes, token request encoding, client authentication, fixed S256 PKCE, client configuration, and optional public client ID. Endpoints must be HTTPS URLs within network origins and free of credentials, query, and fragment. Scopes are at most 32 and unique. `public-client` requires a client ID and `none` client authentication. `user-application` means the user supplies application configuration and is not an additional authentication flow.

The host manages tokens, client secrets, authorization codes, PKCE verifiers, refresh tokens, and redirect addresses. They never enter ordinary fields, static packages, or scripts. Only standard top-level `access_token`, `refresh_token`, and `expires_in` are accepted. There is no token response path or resolver expression. Special endpoint parameters and nonstandard responses are unsupported; arbitrary scripts do not patch them. `parseProviderDeclarations` and Swift `ValidatedProviderDeclarations(data:)` validate `{ authentication, networkOrigins, configuration?, account? }` together: unique field and method IDs, existing acyclic dependencies, valid choices and defaults, origin-contained URL defaults, matching location roles, nonempty unique account methods, HTTPS origin-contained OAuth endpoints, public-client constraints, and unique scopes. Original UTF-8 comparison is used for IDs, dependencies, choice values, and scopes; NFC and NFD are not merged. Missing authentication or origin context does not downgrade to structure-only checks. The trusted host remains responsible for network permission and account ownership.

Host authentication must use an external browser per the [OAuth 2.0 for Native Apps](https://www.rfc-editor.org/rfc/rfc8252.html) specification and bind state, S256, a pre-registered exact redirect, the expected authorization server, and a one-time session according to [OAuth Security Best Current Practice](https://www.rfc-editor.org/rfc/rfc9700.html). An account field or a desktop-stored secret does not prove client identity. Plugins cannot choose arbitrary redirects, embed login pages, or read tokens. The SDK declares these boundaries; real browser authorization and refresh still require production-host acceptance.
