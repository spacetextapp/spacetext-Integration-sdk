import { defineIntegration, type WriteModule } from '@spacetext/integration-sdk';
const module: WriteModule<{}> = {
  async prepare() { return { status: 'no-change', reason: 'equal' }; },
  async apply() { return { status: 'not-written', operationID: '1', reason: 'conflict' }; },
  async verify() { return { originalOperation: 'not-written', currentTarget: 'unknown' }; },
};
const declaration = { id: 'consumer', packageVersion: '1', mappingVersion: '1', hostAPIVersion: '1' as const, contentTypes: ['text/plain'], authentication: 'none' as const, networkOrigins: [] };
const integration = defineIntegration({ declaration, modules: { publish: module } });
if (integration.modules.publish?.prepare !== module.prepare) throw new Error('Lost module method');
let rejected = false;
try { defineIntegration({ declaration, modules: { publish: Object.create(module) } }); } catch { rejected = true; }
if (!rejected) throw new Error('Inherited methods accepted');
