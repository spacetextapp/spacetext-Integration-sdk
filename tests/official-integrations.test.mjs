import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { spawnSync } from 'node:child_process';
import vm from 'node:vm';

const fixtures = JSON.parse(await readFile('fixtures/contract.json', 'utf8'));
const object = name => {
  const value = fixtures.find(item => item.name === name);
  assert.ok(value, `Missing fixture: ${name}`);
  return JSON.parse(value.json);
};

const projects = [
  {
    directory: 'official/feishu-docs',
    id: 'feishu.docs',
    operation: 'sync',
    origin: 'https://open.feishu.cn',
    provider: 'feishu',
    flow: 'device-registration',
    methodScope: 'docx:document:write_only',
    applyBody: { data: { document: { document_id: 'feishu-doc', revision_id: '2' } } },
    verifyBody: { data: { document: { document_id: 'feishu-doc', revision_id: '2' } } }
  },
  {
    directory: 'official/google-drive',
    id: 'google.drive-files',
    operation: 'sync',
    origin: 'https://www.googleapis.com',
    provider: 'google',
    flow: 'browser-pkce',
    methodScope: 'https://www.googleapis.com/auth/drive.file',
    applyBody: { id: 'drive-file', headRevisionId: '2' },
    verifyBody: { id: 'drive-file', headRevisionId: '2' }
  },
  {
    directory: 'official/google-docs',
    id: 'google.docs',
    operation: 'publish',
    origin: 'https://docs.googleapis.com',
    provider: 'google',
    flow: 'browser-pkce',
    methodScope: 'https://www.googleapis.com/auth/documents',
    applyBody: { documentId: 'docs-doc', revisionId: '2' },
    verifyBody: { documentId: 'docs-doc', revisionId: '2' }
  }
];

for (const project of projects) {
  const result = spawnSync(process.execPath, ['cli/index.mjs', 'build', project.directory], {
    cwd: process.cwd(),
    encoding: 'utf8'
  });
  assert.equal(result.status, 0, `${project.directory} build failed: ${result.stderr}`);
}

function loadIntegration(project) {
  const context = vm.createContext({ SpaceIntegration: undefined });
  vm.runInContext(project.bundle, context, { filename: `${project.id}/integration.js` });
  return context.SpaceIntegration.default;
}

function writeBinding(childID) {
  return {
    bindingID: `binding-${childID}`,
    childID,
    planDigest: 'f'.repeat(64),
    resolvedParameterDigest: '9'.repeat(64)
  };
}

function createHost() {
  const calls = [];
  const content = new Map();
  let uploadSequence = 0;
  const host = { project: null, calls, addContent: null };
  const addContent = (text, suppliedDigest, suppliedHandle) => {
    const bytes = Buffer.from(text, 'utf8');
    const handle = suppliedHandle ?? `content-${content.size + 1}`;
    const reference = { handle, digest: suppliedDigest ?? `sha256:${bytes.length}`, revision: '1' };
    content.set(handle, bytes);
    return reference;
  };
  const http = payload => ({
    status: 'ok',
    service: 'http',
    result: 'response',
    sendState: 'notStarted',
    httpStatus: 200,
    headers: [],
    ...payload
  });
  host.addContent = addContent;
  const bridge = {
    async request(frame) {
      host.calls.push(frame);
      if (frame.service === 'checkCancelled') return { status: 'ok', service: frame.service };
      if (frame.service === 'content.readRange') {
        const bytes = content.get(frame.reference.handle);
        assert.ok(bytes, `Unknown content: ${frame.reference.handle}`);
        const output = bytes.subarray(frame.offset, frame.offset + frame.length);
        return {
          status: 'ok',
          service: frame.service,
          bytes: Buffer.from(output).toString('base64'),
          totalBytes: bytes.length
        };
      }
      if (frame.service === 'content.begin') {
        return { status: 'ok', service: frame.service, uploadID: `upload-${++uploadSequence}` };
      }
      if (frame.service === 'content.append') {
        const previous = content.get(frame.uploadID) ?? Buffer.alloc(0);
        content.set(frame.uploadID, Buffer.concat([previous, Buffer.from(frame.bytes, 'base64')]));
        return { status: 'ok', service: frame.service };
      }
      if (frame.service === 'content.commit') {
        const bytes = content.get(frame.uploadID);
        assert.ok(bytes, `Unknown upload: ${frame.uploadID}`);
        const handle = `content-${content.size + 1}`;
        content.delete(frame.uploadID);
        content.set(handle, bytes);
        return {
          status: 'ok',
          service: frame.service,
          reference: { handle, digest: `sha256:saved`, revision: '1' }
        };
      }
      if (frame.service !== 'http') throw new Error(`Unexpected service: ${frame.service}`);
      return host.project.http(frame, { addContent, http });
    }
  };
  host.bridge = bridge;
  return host;
}

function matchingHost(project) {
  const host = createHost();
  if (project.id === 'google.docs') host.addContent('approved', 'sha256:local', 'local-1');
  host.project = { ...project };
  host.project.http = (frame, helpers) => {
    if (frame.method === 'GET' && project.id === 'feishu.docs') {
      return helpers.http({ body: helpers.addContent(JSON.stringify(project.verifyBody), 'sha256:local') });
    }
    if (frame.method === 'GET' && frame.url.includes('/drive/v3/files/') && frame.url.includes('fields=')) {
      return helpers.http({ body: helpers.addContent(JSON.stringify(project.verifyBody), 'sha256:metadata') });
    }
    if (frame.method === 'GET' && frame.url.includes('alt=media')) {
      return helpers.http({ body: helpers.addContent('approved', 'sha256:local') });
    }
    if (frame.method === 'GET' && project.id === 'google.docs') {
      return helpers.http({ body: helpers.addContent(JSON.stringify(googleDocument(project.verifyBody, 'approved')), 'sha256:local') });
    }
    return helpers.http({
      body: helpers.addContent(JSON.stringify(project.applyBody), 'sha256:response'),
      writeBinding: writeBinding(frame.childID ?? 'publish-child')
    });
  };
  return host;
}

function googleDocument(identity, text) {
  return {
    ...identity,
    body: {
      content: [{
        paragraph: {
          elements: [{ textRun: { content: text } }]
        }
      }]
    }
  };
}

function googleReadOr(hostResponse) {
  return (frame, helpers) => {
    if (frame.method === 'GET' && frame.url.includes('/v1/documents/')) {
      return helpers.http({ body: helpers.addContent(JSON.stringify(googleDocument({ documentId: 'docs-doc', revisionId: '2' }, 'approved')), 'sha256:local') });
    }
    return hostResponse;
  };
}

function envelopeMutation(project) {
  return value => {
    value.integrationID = project.id;
    value.packageVersion = '0.0.1-preview.1';
    if (value.payload?.planContext) {
      value.payload.planContext.integrationID = project.id;
      value.payload.planContext.packageVersion = '0.0.1-preview.1';
    }
    if (value.payload?.plan) {
      value.payload.plan.integrationID = project.id;
      value.payload.plan.packageVersion = '0.0.1-preview.1';
    }
    return value;
  };
}

function prepareRequest(project) {
  const materialize = envelopeMutation(project)(object('sync-prepare-materialize-request'));
  materialize.payload.planContext.destinations = [{ origin: project.origin, purpose: 'content' }];
  return materialize;
}

function publishPrepareRequest(project) {
  const local = { handle: 'local-1', digest: 'sha256:local', revision: '1' };
  return {
    protocolVersion: '1',
    hostAPIVersion: '1',
    callID: 'call-publish-1',
    runID: 'run-1',
    operationID: '9007199254740993123456789',
    integrationID: project.id,
    packageVersion: '0.0.1-preview.1',
    module: 'publish',
    deadlineEpochMilliseconds: 9007199254740991,
    cancellationID: 'cancel-1',
    capabilityReferences: ['content-1', 'network-1'],
    phase: 'prepare',
    direction: 'request',
    payload: {
      snapshot: local,
      targetID: 'target-1',
      mappingVersion: '1',
      remotePrecondition: { kind: 'version', version: '1' },
      resourcePolicy: 'approved-handles',
      resources: [],
      destinations: [{ origin: project.origin, purpose: 'content' }]
    }
  };
}

async function publishPlan(module, project) {
  const prepared = await module.prepare(publishPrepareRequest(project), createHost().bridge);
  return prepared.plan;
}

async function publishApplyRequest(module, project) {
  return {
    protocolVersion: '1',
    hostAPIVersion: '1',
    callID: 'call-publish-1',
    runID: 'run-1',
    operationID: '9007199254740993123456789',
    integrationID: project.id,
    packageVersion: '0.0.1-preview.1',
    module: 'publish',
    deadlineEpochMilliseconds: 9007199254740991,
    cancellationID: 'cancel-1',
    capabilityReferences: ['content-1', 'network-1'],
    phase: 'apply',
    direction: 'request',
    payload: {
      plan: await publishPlan(module, project),
      reviewGrantID: 'grant-1'
    }
  };
}

async function publishVerifyRequest(module, project) {
  const plan = await publishPlan(module, project);
  return {
    protocolVersion: '1',
    hostAPIVersion: '1',
    callID: 'call-publish-1',
    runID: 'run-1',
    operationID: '9007199254740993123456789',
    integrationID: project.id,
    packageVersion: '0.0.1-preview.1',
    module: 'publish',
    deadlineEpochMilliseconds: 9007199254740991,
    cancellationID: 'cancel-1',
    capabilityReferences: ['content-1', 'network-1'],
    phase: 'verify',
    direction: 'request',
    payload: {
      plan,
      receipt: {
    status: 'confirmed',
    operationID: '9007199254740993123456789',
    remoteID: 'docs-doc',
    writtenVersion: '2',
      reconciliation: { operationID: '9007199254740993123456789', token: 'docs-doc' }
      },
      localSave: 'saved'
    }
  };
}

for (const project of projects) {
  const bundle = await readFile(`${project.directory}/dist/integration.js`, 'utf8');
  const integration = loadIntegration({ ...project, bundle });
  const module = integration.modules[project.operation];

  test(`${project.id} declares official metadata and authentication`, () => {
    assert.equal(integration.declaration.id, project.id);
    assert.deepEqual([...integration.capabilities], [project.operation]);
    assert.equal(integration.declaration.authentication, 'host-account');
    assert.equal(integration.declaration.account.methods.length, 1);
    assert.equal(integration.declaration.account.methods[0].kind, 'host-platform');
    assert.equal(integration.declaration.account.methods[0].provider, project.provider);
    assert.equal(integration.declaration.account.methods[0].flow, project.flow);
    assert.ok(integration.declaration.account.methods[0].scopes.includes(project.methodScope));
    assert.ok(integration.declaration.networkOrigins.includes(project.origin));
  });

  test(`${project.id} prepare is side-effect-free`, async () => {
    const host = createHost();
    if (project.operation === 'sync') {
      const analyze = envelopeMutation(project)(object('sync-prepare-analyze-request'));
      const materialize = prepareRequest(project);
      await module.prepare(analyze, host.bridge);
      await module.prepare(materialize, host.bridge);
    } else {
      await module.prepare(publishPrepareRequest(project), host.bridge);
    }
    assert.ok(!host.calls.some(call => call.service !== 'checkCancelled'));
  });

  test(`${project.id} apply returns a confirmed receipt with a host binding`, async () => {
    const host = matchingHost(project);
    const request = project.operation === 'sync'
      ? envelopeMutation(project)(object('sync-apply-request'))
      : await publishApplyRequest(module, project);
    const receipt = await module.apply(request, host.bridge);
    if (project.operation === 'sync') {
      assert.equal(receipt.fact, 'confirmed');
      assert.equal(receipt.writeBinding.childID, request.payload.child.childID);
      assert.equal(receipt.writeBinding.planDigest, request.payload.child.planDigest);
    } else {
      assert.equal(receipt.status, 'confirmed');
    }
    assert.equal(host.calls.filter(call => call.service === 'http').length, project.id === 'google.docs' ? 3 : 1);
  });

  test(`${project.id} unknown send results are reported without retry`, async () => {
    const host = matchingHost(project);
    host.project.http = project.id === 'google.docs'
      ? googleReadOr({
      status: 'ok',
      service: 'http',
      result: 'failed',
      sendState: 'possiblySent',
      headers: [],
        writeBinding: writeBinding('child-unknown')
      })
      : () => ({
        status: 'ok',
        service: 'http',
        result: 'failed',
        sendState: 'possiblySent',
        headers: [],
        writeBinding: writeBinding('child-unknown')
      });
    const request = project.operation === 'sync'
      ? envelopeMutation(project)(object('sync-apply-request'))
      : await publishApplyRequest(module, project);
    if (project.operation === 'sync') {
      request.payload.plan.children[0].childID = 'child-unknown';
      request.payload.child.childID = 'child-unknown';
    }
    const receipt = await module.apply(request, host.bridge);
    if (project.operation === 'sync') {
      assert.equal(receipt.fact, 'unknown');
      assert.ok(receipt.writeBinding);
    } else {
      assert.equal(receipt.status, 'unknown');
    }
    const httpCalls = host.calls.filter(call => call.service === 'http');
    assert.equal(httpCalls.length, project.id === 'google.docs' ? 2 : 1);
    if (project.id === 'google.docs') assert.equal(httpCalls.at(-1).method, 'POST');
  });

  if (project.id === 'google.docs') {
    test('google.docs completed response stays confirmed after the socket opens', async () => {
      const host = matchingHost(project);
      const original = host.project.http;
      host.project.http = (frame, helpers) => ({
        ...original(frame, helpers),
        sendState: 'possiblySent'
      });
      const request = await publishApplyRequest(module, project);
      const receipt = await module.apply(request, host.bridge);
      assert.equal(receipt.status, 'confirmed');
      assert.equal(receipt.remoteID, request.payload.plan.targetID);
      assert.ok(receipt.writtenVersion);
    });

    test('google.docs completed error response is not an unknown write', async () => {
      const host = matchingHost(project);
      host.project.http = googleReadOr({
        status: 'ok',
        service: 'http',
        result: 'response',
        sendState: 'possiblySent',
        httpStatus: 400,
        headers: []
      });
      const request = await publishApplyRequest(module, project);
      const receipt = await module.apply(request, host.bridge);
      assert.equal(receipt.status, 'not-written');
    });

    test('google.docs keeps the required trailing newline', async () => {
      const host = matchingHost(project);
      host.project.http = (frame, helpers) => {
        if (frame.method === 'GET' && frame.url.includes('/v1/documents/')) {
          return helpers.http({
            body: helpers.addContent(
              JSON.stringify(googleDocument({ documentId: 'docs-doc', revisionId: '2' }, 'approved\n')),
              'sha256:local'
            )
          });
        }
        return helpers.http({
          body: helpers.addContent(JSON.stringify(project.applyBody), 'sha256:response')
        });
      };
      const request = await publishApplyRequest(module, project);
      const receipt = await module.apply(request, host.bridge);
      assert.equal(receipt.status, 'confirmed');
      const encoded = host.calls
        .filter(call => call.service === 'content.append')
        .map(call => Buffer.from(call.bytes, 'base64').toString('utf8'))
        .join('');
      const body = JSON.parse(encoded.slice(encoded.indexOf('{')));
      assert.equal(body.requests[0].deleteContentRange.range.endIndex, 9);
    });
  }

  test(`${project.id} rejected writes do not claim success`, async () => {
    const host = matchingHost(project);
    host.project.http = project.id === 'google.docs'
      ? googleReadOr({
        status: 'ok',
        service: 'http',
        result: 'rejected',
        sendState: 'notStarted',
        headers: []
      })
      : () => ({
        status: 'ok',
        service: 'http',
        result: 'rejected',
        sendState: 'notStarted',
        headers: []
      });
    const request = project.operation === 'sync'
      ? envelopeMutation(project)(object('sync-apply-request'))
      : await publishApplyRequest(module, project);
    const receipt = await module.apply(request, host.bridge);
    if (project.operation === 'sync') assert.equal(receipt.fact, 'not-written');
    else assert.equal(receipt.status, 'not-written');
  });

  test(`${project.id} verify reports target state without writing`, async () => {
    const host = matchingHost(project);
    const request = project.operation === 'sync'
      ? envelopeMutation(project)(object('sync-verify-request'))
      : await publishVerifyRequest(module, project);
    const result = await module.verify(request, host.bridge);
    assert.equal(result.currentTarget, 'matches-plan');
    assert.ok(!host.calls.some(call => call.service === 'http' && call.method !== 'GET'));
  });

  test(`${project.id} verify reports changed and missing targets`, async () => {
    const host = matchingHost(project);
    host.project.http = (frame, helpers) => {
      if (project.id === 'google.docs') {
        return helpers.http({
          body: helpers.addContent(JSON.stringify(googleDocument(project.verifyBody, 'changed')), 'sha256:changed')
        });
      }
      if (frame.method === 'GET' && frame.url.includes('/drive/v3/files/') && frame.url.includes('fields=')) {
        return helpers.http({ body: helpers.addContent(JSON.stringify(project.verifyBody), 'sha256:metadata') });
      }
      if (frame.method === 'GET' && frame.url.includes('alt=media')) {
        return helpers.http({ body: helpers.addContent('changed', 'sha256:changed') });
      }
      return helpers.http({
        body: helpers.addContent(JSON.stringify(project.verifyBody), 'sha256:changed')
      });
    };
    const request = project.operation === 'sync'
      ? envelopeMutation(project)(object('sync-verify-request'))
      : await publishVerifyRequest(module, project);
    const changed = await module.verify(request, host.bridge);
    assert.equal(changed.currentTarget, 'changed');

    const missingHost = matchingHost(project);
    missingHost.project.http = () => ({
      status: 'ok',
      service: 'http',
      result: 'response',
      sendState: 'notStarted',
      httpStatus: 404,
      headers: []
    });
    const missing = await module.verify(request, missingHost.bridge);
    assert.equal(missing.currentTarget, 'missing');
  });

  if (project.id.startsWith('google.')) {
    const validationRequest = value => ({
      protocolVersion: '1',
      hostAPIVersion: '1',
      requestID: 'validation-request',
      generation: 1,
      installationID: 'installation',
      installationGeneration: 1,
      integrationID: project.id,
      packageVersion: '0.0.2-preview.1',
      provider: 'configuration.validate',
      deadlineEpochMilliseconds: 1000,
      cancellationID: 'validation-cancel',
      capabilityReferences: [],
      payload: value
    });
    test(`${project.id} configuration validation reads remote metadata`, async () => {
      const host = matchingHost(project);
      const remoteTarget = project.id === 'google.docs' ? project.verifyBody.documentId : project.verifyBody.id;
      const request = validationRequest({ values: [{ fieldID: 'target', value: remoteTarget }] });
      host.project.http = (frame, helpers) => helpers.http({
        body: helpers.addContent(JSON.stringify({ id: remoteTarget }), 'sha256:validation-metadata')
      });
      const result = await integration.providers.configuration.validate(request, host.bridge);
      assert.equal(result.errors.length, 0);
      const httpCalls = host.calls.filter(call => call.service === 'http');
      assert.equal(httpCalls.length, 1);
      assert.equal(httpCalls[0].method, 'GET');
      assert.equal(httpCalls[0].url, `https://www.googleapis.com/drive/v3/files/${remoteTarget}?fields=id`);
    });

    test(`${project.id} configuration validation reports actionable remote errors`, async () => {
      const host = matchingHost(project);
      host.project.http = () => ({
        status: 'ok',
        service: 'http',
        result: 'response',
        sendState: 'notStarted',
        httpStatus: 403,
        headers: []
      });
      const request = validationRequest({ values: [{ fieldID: 'target', value: 'forbidden-target' }] });
      const result = await integration.providers.configuration.validate(request, host.bridge);
      assert.equal(result.errors.length, 1);
      assert.equal(result.errors[0].fieldID, 'target');
      assert.equal(result.errors[0].code, 'permission-denied');
      assert.match(result.errors[0].message, /Grant access/);
    });
  }
}

test('official package IDs preserve confirmed public names', () => {
  assert.deepEqual(projects.map(project => project.id), [
    'feishu.docs',
    'google.drive-files',
    'google.docs'
  ]);
});
