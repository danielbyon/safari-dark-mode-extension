import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { createPauseEverywhereReader, dispatch, validateMessage } from "../../../../SafariWebExtension/Resources/src/native-messages.ts";
import { evaluate } from "../../../../Experiments/PreferenceContracts/Web/src/resolver.ts";
import {
  copyThemeName,
  normalizeThemeName,
  themeNameComparisonKey,
  themeNameGraphemes,
} from "../../../../Experiments/PreferenceContracts/Web/src/theme-names.ts";

const vectorURL = new URL("../PreferencePersistenceTests/Fixtures/preference-contract-vectors.json", import.meta.url);
const vectors = JSON.parse(readFileSync(vectorURL, "utf8"));
const wireCopy = value => JSON.parse(JSON.stringify(value));

test("message shape checks require own scope and preference members", async () => {
  const inheritedScope = Object.create({ kind: "global" });
  inheritedScope.unexpected = true;
  const inheritedPreference = Object.assign(Object.create({ baseRevision: 0 }), {
    version: 1,
    operationID: "60000000-0000-4000-8000-000000000034",
    unexpected: true,
    target: { scope: { kind: "page", host: "example.com", path: "/settings/" }, expected: null },
    action: "edit",
    edits: { link: "blue" },
  });
  const malformed = [
    { version: 1, requestID: "inherited-scope-member", operation: "read", scope: inheritedScope },
    { version: 1, requestID: "inherited-preference-member", operation: "apply", preference: inheritedPreference },
  ];

  for (const envelope of malformed) {
    let reachedNative = false;
    const reply = await dispatch(envelope, async () => {
      reachedNative = true;
      return {};
    });
    assert.equal(reply.error, "invalid-request", envelope.requestID);
    assert.equal(reachedNative, false, envelope.requestID);
  }
});

test("Pause Everywhere sends one correlated device read through native messaging", async () => {
  const requestID = "pause-readback-1";
  const calls = [];
  const read = createPauseEverywhereReader({
    id: "com.example.DarkModeSafari.debug.Extension",
    sendNativeMessage: async (application, message) => {
      calls.push({ application, message });
      return {
        version: 1,
        requestID,
        status: "success",
        snapshot: {
          version: 1,
          revision: 3,
          scope: { kind: "device" },
          incarnation: "device-incarnation",
          fields: { paused: true },
        },
      };
    },
  }, () => requestID);

  const reply = await read();
  assert.equal(calls.length, 1);
  assert.equal(calls[0].application, "com.example.DarkModeSafari.debug.Extension");
  assert.deepEqual(calls[0].message, {
    version: 1,
    requestID,
    operation: "read",
    scope: { kind: "device" },
  });
  assert.deepEqual(reply.snapshot.fields, { paused: true });
  assert.equal(reply.requestID, requestID);

  let emptyIDReachedNative = false;
  const emptyIDReply = await createPauseEverywhereReader({
    id: "com.example.DarkModeSafari.debug.Extension",
    sendNativeMessage: async () => {
      emptyIDReachedNative = true;
      throw new Error("empty request IDs must be rejected before native messaging");
    },
  }, () => "")();
  assert.equal(emptyIDReply.error, "invalid-request");
  assert.equal(emptyIDReachedNative, false);
});

test("Pause Everywhere accepts only the fixed device read snapshot", async () => {
  const snapshot = {
    version: 1,
    revision: 3,
    scope: { kind: "device" },
    incarnation: null,
    fields: {},
  };
  const makeRead = response => createPauseEverywhereReader({
    id: "com.example.DarkModeSafari.debug.Extension",
    sendNativeMessage: async (_application, message) => response(message.requestID),
  }, () => "pause-readback-validation");
  const success = value => requestID => ({
    version: 1, requestID, status: "success", snapshot: value,
  });

  for (const fields of [{}, { paused: false }, { paused: true }]) {
    assert.deepEqual(await makeRead(success({ ...snapshot, fields }))(), {
      version: 1, requestID: "pause-readback-validation", status: "success", snapshot: { ...snapshot, fields },
    });
  }
  for (const [label, changes] of [
    ["wrong snapshot version", { version: 2 }],
    ["wrong scope", { scope: { kind: "global" } }],
    ["noncanonical scope", { scope: { kind: "device", unexpected: true } }],
    ["mutation receipt", { operationID: "operation" }],
    ["explicit null receipt", { operationID: null }],
    ["null is not a read value", { fields: { paused: null } }],
    ["string pause", { fields: { paused: "false" } }],
    ["number pause", { fields: { paused: 0 } }],
    ["unrelated field", { fields: { paused: false, theme: "unrelated" } }],
  ]) {
    assert.deepEqual(await makeRead(success({ ...snapshot, ...changes }))(), {
      version: 1, requestID: "pause-readback-validation", status: "failure", error: "invalid-response",
    }, label);
  }
  assert.deepEqual(await makeRead(requestID => ({
    version: 1, requestID, status: "failure", error: "unavailable",
  }))(), {
    version: 1, requestID: "pause-readback-validation", status: "failure", error: "unavailable",
  });
  assert.deepEqual(await makeRead(() => success(snapshot)("different-request"))(), {
    version: 1, requestID: "pause-readback-validation", status: "failure", error: "correlation-mismatch",
  });
});

test("packaged background starts once and reads fresh state on demand in the same runtime", async () => {
  const previousBrowser = Object.getOwnPropertyDescriptor(globalThis, "browser");
  const calls = [];
  let consideredPaused = false;
  let runtimeMessageListeners = 0;
  Object.defineProperty(globalThis, "browser", {
    configurable: true,
    value: {
      runtime: {
        id: "com.example.DarkModeSafari.debug.Extension",
        onMessage: { addListener: () => { runtimeMessageListeners += 1; } },
        sendNativeMessage: async (application, message) => {
          calls.push({ application, message });
          return {
            version: 1,
            requestID: message.requestID,
            status: "success",
            snapshot: {
              version: 1,
              revision: consideredPaused ? 4 : 3,
              scope: { kind: "device" },
              incarnation: "device-incarnation",
              fields: { paused: consideredPaused },
            },
          };
        },
      },
    },
  });

  try {
    const backgroundURL = new URL("../../../../SafariWebExtension/Resources/Generated/background.js", import.meta.url);
    backgroundURL.searchParams.set("test", crypto.randomUUID());
    await import(backgroundURL.href);
    const background = globalThis.SafariPauseEverywhere;
    const initial = await background.readback;
    assert.equal(calls.length, 1, "loading the packaged background starts exactly one read");

    const first = await background.read();
    consideredPaused = true;
    const second = await background.read();
    assert.equal(globalThis.SafariPauseEverywhere, background, "no reload or replacement of the background binding");
    assert.equal(runtimeMessageListeners, 0, "no general runtime message relay");
    assert.equal(calls.length, 3);
    assert.equal(new Set(calls.map(call => call.message.requestID)).size, 3);
    for (const [index, expected] of [false, false, true].entries()) {
      const { application, message } = calls[index];
      const reply = [initial, first, second][index];
      assert.equal(application, "com.example.DarkModeSafari.debug.Extension");
      assert.equal(typeof message.requestID, "string");
      assert.notEqual(message.requestID, "");
      assert.deepEqual(message, {
        version: 1, requestID: message.requestID, operation: "read", scope: { kind: "device" },
      });
      assert.equal(reply.requestID, message.requestID);
      assert.deepEqual(reply.snapshot.fields, { paused: expected });
    }
  } finally {
    if (previousBrowser) Object.defineProperty(globalThis, "browser", previousBrowser);
    else delete globalThis.browser;
  }
});

test("production extension messages follow shared version and failure vectors", async () => {
  const cases = vectors.messages;
  assert.equal(validateMessage({ ...cases.read, version: cases.version }).requestID, cases.read.requestID);
  let calls = 0;
  const accessEnvelope = { version: cases.version, requestID: cases.access.requestID, operation: cases.access.operation };
  const access = await dispatch(accessEnvelope, async message => {
    calls += 1;
    return wireCopy(cases.access.expectedResponse);
  });
  assert.deepEqual(access, cases.access.expectedResponse);
  assert.equal(calls, 1, "access authority is supplied by native, never inferred in browser code");

  const applyRequest = { version: cases.version, requestID: cases.apply.requestID,
    operation: cases.apply.operation, preference: cases.apply.preference };
  const applied = await dispatch(applyRequest, async message => {
    calls += 1;
    return wireCopy(cases.apply.expectedResponse);
  });
  assert.deepEqual(applied, cases.apply.expectedResponse);
  assert.equal(applied.requestID, cases.apply.requestID);
  assert.equal(applied.snapshot.revision, cases.apply.expectedRevision);
  assert.equal(applied.snapshot.incarnation, cases.apply.expectedIncarnation);
  assert.equal(applied.snapshot.operationID, cases.apply.preference.operationID);

  for (const vector of Object.values(cases.invariants)) {
    const envelope = { version: cases.version, requestID: vector.requestID,
      operation: vector.operation, preference: vector.preference };
    const expectedResponse = vector.expectedResponse;
    const forwarded = await dispatch(envelope, async message => {
      assert.deepEqual(message, envelope, `${vector.requestID} reaches native without mutation of its contract`);
      return wireCopy(expectedResponse);
    });
    assert.deepEqual(forwarded, expectedResponse);
  }

  const invalidScope = cases.invalidScope;
  let invalidScopeReachedNative = false;
  const scopeReply = await dispatch(Object.fromEntries(Object.entries(invalidScope).filter(([key]) => !["expectedError", "expectedResponse"].includes(key))), async message => {
    invalidScopeReachedNative = true;
    assert.deepEqual(message.scope, invalidScope.scope);
    return wireCopy(invalidScope.expectedResponse);
  });
  assert.deepEqual(scopeReply, invalidScope.expectedResponse);
  assert.equal(invalidScopeReachedNative, false);

  for (const item of [cases.unsupportedVersion, cases.malformed]) {
    let reachedNative = false;
    const envelope = Object.fromEntries(["version", "requestID", "operation", "scope", "preference"]
      .filter(key => key in item).map(key => [key, item[key]]));
    const reply = await dispatch(envelope, async () => { reachedNative = true; throw new Error("must not reach native"); });
    assert.equal(reply.error, item.expectedError);
    if (item.expectedResponse) assert.deepEqual(reply, item.expectedResponse);
    assert.equal(reachedNative, false);
  }
  for (const item of Object.values(cases.malformedPayloads)) {
    let reachedNative = false;
    const { expectedError, expectedResponse: _expectedResponse, ...envelope } = item;
    const reply = await dispatch(envelope, async () => { reachedNative = true; throw new Error("malformed message must not reach native"); });
    assert.equal(reply.error, expectedError, item.requestID);
    assert.equal(reachedNative, false, item.requestID);
  }
  for (const vector of Object.values(cases.semanticPreferenceFailures)) {
    const { expectedError, expectedResponse, ...envelope } = vector;
    let reachedNative = false;
    const reply = await dispatch(envelope, async message => {
      reachedNative = true;
      assert.deepEqual(message, envelope, vector.requestID);
      return wireCopy(expectedResponse);
    });
    assert.equal(reachedNative, true, vector.requestID);
    assert.equal(reply.error, expectedError, vector.requestID);
    assert.deepEqual(reply, expectedResponse);
  }
  const mismatched = await dispatch({ ...cases.read, version: cases.version }, async () => ({ version: 1, requestID: "other", status: "success" }));
  assert.equal(mismatched.error, "correlation-mismatch");
  const malformedReply = await dispatch({ ...cases.read, version: cases.version }, async message => ({
    version: 1, requestID: message.requestID, status: "success", snapshot: { revision: 0 },
  }));
  assert.equal(malformedReply.error, "invalid-response");

  const unknownVector = cases.unsupportedOperation;
  let unknownReachedNative = false;
  const unknown = await dispatch(Object.fromEntries(Object.entries(unknownVector).filter(([key]) => !["expectedError", "expectedResponse"].includes(key))), async () => {
    unknownReachedNative = true;
    throw new Error("unsupported operation must be rejected before forwarding");
  });
  assert.equal(unknown.error, cases.unsupportedOperation.expectedError);
  assert.deepEqual(unknown, unknownVector.expectedResponse);
  assert.equal(unknownReachedNative, false);
  let emptyIDReachedNative = false;
  const emptyID = await dispatch({ version: 1, requestID: "", operation: "access" }, async () => {
    emptyIDReachedNative = true;
    return {};
  });
  assert.equal(emptyID.error, "invalid-request");
  assert.equal(emptyIDReachedNative, false);
});

test("native reply snapshots match the shared Swift Codable shape", async () => {
  const cases = vectors.messages.responseValidation;
  for (const vector of Object.values(cases)) {
    const request = {
      version: 1,
      requestID: vector.response.requestID,
      operation: "read",
      scope: { kind: "global" },
    };
    let reachedNative = false;
    const reply = await dispatch(request, async () => {
      reachedNative = true;
      return wireCopy(vector.response);
    });
    assert.equal(reachedNative, true, vector.response.requestID);
    if (vector.valid) {
      assert.deepEqual(reply, vector.response, vector.response.requestID);
    } else {
      assert.deepEqual(reply, {
        version: 1,
        requestID: vector.response.requestID,
        status: "failure",
        error: "invalid-response",
      }, vector.response.requestID);
    }
  }
});

test("browser theme naming matches the shared Unicode 16 vectors", () => {
  assert.equal(vectors.unicodeVersion, "16.0.0");
  for (const vector of vectors.themeNames) {
    assert.equal(normalizeThemeName(vector.input), vector.normalized);
    assert.equal(themeNameComparisonKey(vector.input), vector.comparisonKey);
    assert.equal(themeNameGraphemes(vector.input).length, vector.graphemeCount);
  }
  assert.equal(copyThemeName(vectors.copyName.source, vectors.copyName.occupied), vectors.copyName.expected);
});

test("browser save projection preserves the observed target incarnation in the native request", () => {
  const mutation = vectors.mutation;
  const projection = evaluate({
    op: "patch",
    target: { scope: mutation.scope, expected: mutation.expectedIncarnation },
    edits: mutation.edits,
  });

  assert.deepEqual(projection, { scope: mutation.scope, edits: mutation.edits });

  const nativeRequest = {
    operationID: mutation.operationID,
    baseRevision: mutation.baseRevision,
    target: { scope: projection.scope, expected: mutation.expectedIncarnation },
    edits: projection.edits,
  };
  assert.deepEqual(nativeRequest, {
    operationID: mutation.operationID,
    baseRevision: mutation.baseRevision,
    target: { scope: mutation.scope, expected: mutation.expectedIncarnation },
    edits: mutation.edits,
  });
});

test("browser resolver follows retained replacements and preserves saved references", () => {
  const scenario = vectors.retirement;
  const result = evaluate({
    op: "resolve",
    url: scenario.url,
    source: "committed",
    saved: scenario.browserSnapshot,
  });

  assert.equal(result.appearance.theme, scenario.expected.resolvedTheme);
  assert.equal(result.appearance.link, scenario.expected.link);
  assert.equal(result.appearance.brightness, scenario.expected.brightness);
  assert.equal(result.appearance.text, scenario.expected.text);
  assert.deepEqual(result.sources.theme, scenario.scope);
  assert.deepEqual(result.sources.text, { kind: "theme", themeID: scenario.expected.resolvedTheme });
  assert.equal(
    scenario.browserSnapshot.records.find((record) => record.scope.kind === "host").fields.theme,
    scenario.expected.savedReference,
  );

  for (const fallback of scenario.fallbackCases) {
    const inherited = evaluate({
      op: "resolve",
      url: scenario.url,
      source: "committed",
      saved: { ...scenario.browserSnapshot, replacements: fallback.replacements },
    });
    assert.equal(inherited.appearance.theme, fallback.expectedTheme);
    assert.equal(inherited.appearance.link, scenario.expected.link);
    assert.equal(inherited.appearance.brightness, scenario.expected.brightness);
  }
});

test("browser grapheme segmentation passes the shared Unicode 16 conformance data", () => {
  const fixtureURL = new URL("../PreferencePersistenceTests/Fixtures/GraphemeBreakTest-16.txt", import.meta.url);
  const fixture = readFileSync(fixtureURL, "utf8");
  for (const [lineNumber, rawLine] of fixture.split(/\r?\n/).entries()) {
    const tokens = rawLine.split("#", 1)[0].trim().split(/\s+/).filter(Boolean);
    if (tokens.length === 0) continue;
    const expected = [];
    let current = "";
    for (const token of tokens) {
      if (token === "÷") {
        if (current.length > 0) expected.push(current);
        current = "";
      } else if (token !== "×") {
        current += String.fromCodePoint(Number.parseInt(token, 16));
      }
    }
    if (current.length > 0) expected.push(current);
    assert.deepEqual(themeNameGraphemes(expected.join("")), expected, `Unicode 16 test line ${lineNumber + 1}`);
  }
});

test("committed delivery requires an explicit result for every applicable scope", async () => {
  const {readCommittedAppearance} = await import("../../../../SafariWebExtension/Resources/src/committed-appearance.ts");
  const url = vectors.retirement.url;
  assert.deepEqual(evaluate({op:"matching-scopes",url}), vectors.appearanceScopes);
  const present = (scope, fields) => ({scope, state:"present", incarnation:["global","device"].includes(scope.kind) ? scope.kind : vectors.mutation.operationID, fields});
  const scopes = [present({kind:"global"}, {}), present({kind:"device"}, {activation:"on"}),
    ...vectors.appearanceScopes.map(scope => ({scope,state:"absent"}))];
  scopes[scopes.length-1] = present(scopes.at(-1).scope, {activation:"off"});
  const projection = {scopes,revision:6,paused:false,themes:[]};
  let resolved = 0;
  const run = mutate => readCommittedAppearance({
    id:"extension", async sendNativeMessage(id,message) {
      assert.equal(id,"extension");
      assert.deepEqual(message.scopes,vectors.appearanceScopes);
      const reply = {version:1, requestID:"current", operation:"readCommittedAppearance", status:"success",
        projection:structuredClone(projection)};
      mutate(reply.projection,reply);
      return reply;
    },
  }, input => {
    if (input.op === "render") resolved++;
    return evaluate(input);
  }, url, "current");
  assert.equal((await run(()=>{})).resolved.activation,"off");
  assert.equal((await run(p=>{ p.scopes[p.scopes.length-1]={scope:scopes.at(-1).scope,state:"absent"}; })).resolved.activation,"on");
  for (const corrupt of [
    p=>p.scopes.pop(), p=>p.scopes.push(p.scopes.at(-1)), p=>p.scopes.shift(),
    p=>{p.scopes.at(-1).scope.path="/other";}, p=>{delete p.scopes.at(-1).incarnation;},
    p=>{p.scopes[1]={scope:{kind:"device"},state:"absent"};},
    p=>{p.paused=true;}, p=>{p.revision=-1;}, p=>{p.scopes[0].fields.theme="missing";},
    p=>{p.scopes.at(-1).state="absent";}, (_,r)=>{r.requestID="old";},
    (_,r)=>{r.operation="read";}, (_,r)=>{r.version=2;},
  ]) await assert.rejects(run(corrupt), /invalid-committed/);
  assert.equal(resolved,2);
  const theme = await run(p=>{
    p.scopes[0].fields.theme="forest";
    p.themes = [
      {scope:{kind:"theme",themeID:"forest"},state:"replace",replacement:"final"},
      {...present({kind:"theme",themeID:"final"},{text:"linen"}),incarnation:vectors.mutation.operationID},
    ];
  });
  assert.equal(theme.resolved.appearance.text,"linen");
});
