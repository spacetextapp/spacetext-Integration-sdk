import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseEnvelope } from '@spacetext/integration-sdk/protocol-node';
const input = JSON.parse(readFileSync('input.json','utf8'));
assert.equal(parseEnvelope(JSON.stringify(input)).operationID, '9007199254740993123456789');
for (const invalid of ['\ud800', '\udc00']) assert.throws(() => parseEnvelope(JSON.stringify({ ...input, integrationID: invalid })));
assert.equal(parseEnvelope(JSON.stringify({ ...input, integrationID: '😀' })).integrationID, '😀');
assert.throws(() => parseEnvelope(JSON.stringify({ ...input, unexpectedPermission: true })));
