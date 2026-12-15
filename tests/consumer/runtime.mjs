import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parseEnvelope } from '@spacetext/integration-sdk/protocol-node';
const input = JSON.parse(readFileSync('input.json','utf8'));
assert.equal(parseEnvelope(JSON.stringify(input)).operationID, '9007199254740993123456789');
for (const invalid of ['\ud800', '\udc00']) assert.throws(() => parseEnvelope(JSON.stringify({ ...input, integrationID: invalid })));
assert.equal(parseEnvelope(JSON.stringify({ ...input, integrationID: '😀' })).integrationID, '😀');
assert.throws(() => parseEnvelope(JSON.stringify({ ...input, unexpectedPermission: true })));

const providers = await import('@spacetext/integration-sdk/protocol-node');
const providerInput = {protocolVersion:'1',hostAPIVersion:'1',requestID:'q',generation:1,installationID:'installation',installationGeneration:1,integrationID:'consumer',packageVersion:'1',provider:'remote.read',deadlineEpochMilliseconds:100,cancellationID:'c',capabilityReferences:[],payload:{targetID:'remote',values:[]}};
providers.parseProviderRequest(JSON.stringify(providerInput));
assert.throws(()=>providers.parseProviderRequest(JSON.stringify({...providerInput,accessToken:'forbidden'})));
assert.throws(()=>providers.parseEnvelope(JSON.stringify(providerInput)));
