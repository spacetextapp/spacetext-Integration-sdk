# Official integration preview

This directory contains the official reference packages for Feishu Docs, Google Drive files, and Google Docs publishing. They are reference implementations of the Integration SDK contract and are bundled by Space Text as built-in platform support. A host may keep its built-in set authoritative while still requiring explicit installation for third-party packages. All packages are at `0.0.2-preview.1`. They implement real provider queries and platform mappings, but package construction and mock-host checks do not by themselves prove real-platform acceptance.

## Packages and capabilities

| Package | Integration ID | Capability | Platform scope |
| --- | --- | --- | --- |
| `official/feishu-docs` | `feishu.docs` | Two-way `sync` | Feishu Docs text snapshots |
| `official/google-drive` | `google.drive-files` | Two-way `sync` | Google Drive native files |
| `official/google-docs` | `google.docs` | One-way `publish` | Google Docs creation and updates |

All packages declare `host-account` and use host-managed platform authentication with browser PKCE S256. The SDK does not store tokens, client credentials, authorization codes, PKCE verifiers, refresh tokens, or redirects. Feishu and Google are both host-platform methods, so users authorize a platform account instead of entering application IDs or credentials in the plugin configuration.

The Feishu authorization and token endpoints are fixed to `https://open.feishu.cn`. Google authorization and token endpoints are limited to `https://accounts.google.com` and `https://oauth2.googleapis.com`; API traffic is limited to `https://www.googleapis.com` and, for Google Docs, `https://docs.googleapis.com`.

## Destination selection and reads

Every package exposes a required `target` location field. The configuration provider validates a selected destination with a real GET metadata request. Missing, forbidden, unauthenticated, unsupported, and changed remote states map to field errors that tell the user what to do next. A missing selection remains a required-field error.

`locations.query` lists existing platform documents or files with search, bounded pages, and a cursor for the next page. Feishu lists documents from Drive root. Google Docs lists native Google Docs through Drive. Google Drive lists native files. `remote.read` only performs GET requests, returns a snapshot, and preserves strict remote identity and revision semantics. It rejects an identity mismatch and reports an expected-revision mismatch as `changed`.

The remote read contract is independent of write capability. A successful read does not create a receipt, add import or two-way capability, or establish a dual baseline.

## Sync and publish behavior

Sync packages generate local identity mappings and plans in `prepare`; that phase sends no write request. Materialize creates a conditional write child. `apply` constructs confirmed or unknown receipts only from a real host `writeBinding`; a possibly-sent request without a host binding throws instead of pretending that nothing was written. `verify` reads the target and reports `matches-plan`, `changed`, `missing`, or `unknown`.

Google Drive records that this preview has no authoritative evidence of a true conditional-update API. The version precondition still requires host authorization and a real platform probe. It is not established platform semantics.

Google Docs is a one-way publish package with creation and update plans. It does not import or provide read-back two-way synchronization. `prepare` sends no write request. `apply` distinguishes confirmed, unknown, and not-written results. `verify` reads only operation and target state. Unknown results are never retried automatically.

## Current limits

- Candidate endpoint, scope, request mappings, and platform error interpretations still require isolated real-account experiments for Feishu and Google.
- Feishu rich text styles, tables, comments, and permission policies are not fully mapped. The first version processes only the approved text snapshot.
- Feishu location listing may require a coordinated Drive read scope in addition to the document scopes currently declared.
- Google Drive processes native-file media content only. The first version does not migrate folder structures or perform multi-resource transactions.
- Google Docs publishes text snapshots only. The first version does not map Space rich-text blocks or support import.
- `google.drive-files` is the confirmed public ID. Package validation permits capital letters after the first dot; protocol identity compares the original string.
- SDK and official-package builds, type checks, provider unit tests, and mock-host regressions prove protocol structure and adapter logic. They do not prove real network behavior, real writes, or production-host acceptance.
