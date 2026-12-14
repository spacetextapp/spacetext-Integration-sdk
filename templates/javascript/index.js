import { defineIntegration } from '@spacetext/integration-sdk';

export default defineIntegration({
  declaration: {
    id: 'example.integration', mappingVersion: '1', contentTypes: ['text/plain'],
    authentication: 'none', networkOrigins: [],
  },
  modules: {
    publish: {
      async prepare() { return { status: 'blocked', code: 'unsupported', reason: 'Configure your platform adapter before publishing' }; },
      async apply(request) { return { status: 'not-written', operationID: request.operationID, reason: 'Platform adapter is not configured' }; },
      async verify() { return { originalOperation: 'unknown', currentTarget: 'unknown' }; },
    },
  },
});
