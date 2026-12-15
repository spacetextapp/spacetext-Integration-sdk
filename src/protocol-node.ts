import { decodeWireUTF8 } from './host-services.js';
import { Ajv2020 } from 'ajv/dist/2020.js';
import schema from '../schema/protocol-v1.schema.json' with { type: 'json' };
import { wireLimits } from './wire-limits.generated.js';
import type { ProtocolEnvelope } from './protocol.generated.js';
export type * from './protocol.generated.js';
const validate = new Ajv2020({ strict: true }).addKeyword('x-wireLimits').compile(schema);
function inspect(value: unknown): number {
  if (typeof value === 'string') {
    for (let index = 0; index < value.length; index++) {
      const unit = value.charCodeAt(index);
      if (unit >= 0xd800 && unit <= 0xdbff) {
        const next = value.charCodeAt(++index);
        if (!(next >= 0xdc00 && next <= 0xdfff)) throw new Error('Unpaired Unicode surrogate');
      } else if (unit >= 0xdc00 && unit <= 0xdfff) throw new Error('Unpaired Unicode surrogate');
    }
  }
  if (value !== null && typeof value === 'object') {
    let maximum = 0;
    for (const [key, child] of Object.entries(value)) {
      inspect(key);
      maximum = Math.max(maximum, inspect(child));
    }
    return 1 + maximum;
  }
  return 0;
}
export function parseEnvelope(json: string | Uint8Array): ProtocolEnvelope {
  const value: unknown = JSON.parse(decodeWireUTF8(json));
  if (inspect(value) > wireLimits.maxDepth || !validate(value)) throw new Error('Invalid protocol envelope');
  return value as ProtocolEnvelope;
}

export { parseHostServiceRequest, parseHostServiceResponse } from './host-services.js';

export { parseProviderRequest, parseProviderResponse, parseProviderDeclarations } from './providers.js';
export {
  parseSyncPrepareRequest,
  parseSyncPrepareResponse,
  parseSyncApplyRequest,
  parseSyncApplyResponse,
  parseSyncVerifyRequest,
  parseSyncVerifyResponse
} from './sync.js';
