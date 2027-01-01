/** Versioned browser/native message shapes. Native code remains authoritative for access and persistence. */
import {NativeAccess, type AccessResult} from "./shared/activation.ts";

export type Message = {
  version: number;
  requestID: string;
  operation: string;
  scope?: unknown;
  scopes?: readonly unknown[];
  preference?: unknown;
};
type MessageReply = {
  version: number;
  requestID: string;
  status: "success" | "failure";
  snapshot?: unknown;
  error?: string;
};
export type NativeAccessReply = {
  version: 3;
  requestID: string;
  revision: number;
  status: "valid" | "inactive" | "unknown" | "refreshing";
  evidence?: {validity: {kind: "finite"; validUntil: number} | {kind: "nonExpiring"}};
};
export type Reply = MessageReply | NativeAccessReply;
export type NativePort = (message: Message) => Promise<unknown>;

const swiftIntegerLimit = 2 ** 63;

function isSwiftInteger(value: unknown): value is number {
  return typeof value === "number" && Number.isInteger(value) &&
    value >= -swiftIntegerLimit && value < swiftIntegerLimit;
}

export function hasExactKeys(value: Record<string, unknown>, keys: string[]): boolean {
  return Object.keys(value).length === keys.length &&
    keys.every(key => Object.hasOwn(value, key));
}

function isCanonicalHost(host: string): boolean {
  if (host.startsWith("[") && host.endsWith("]")) {
    try { return new URL(`http://${host}/`).hostname === host; }
    catch { return false; }
  }
  const name = host.endsWith(".") ? host.slice(0, -1) : host;
  const labels = name.split(".");
  if (name.length > 253 || labels.some(label => label.length < 1 || label.length > 63 ||
      !/^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$/.test(label))) return false;
  const last = labels[labels.length - 1];
  if (/^\d+$/.test(last) || /^0x[0-9a-f]*$/.test(last)) {
    return labels.length === 4 && labels.every(label => {
      if (!/^\d+$/.test(label)) return false;
      const value = Number(label);
      return value <= 255 && String(value) === label;
    });
  }
  return true;
}

function isSerializedPath(path: string): boolean {
  if (!path.startsWith("/") || /[^\x21-\x7e]|["#<>?\\{}\x60]/.test(path) || /%(?![0-9a-f]{2})/i.test(path)) return false;
  return path.split("/").every(segment => {
    const dots = segment.replace(/%2e/gi, ".");
    return dots !== "." && dots !== "..";
  });
}

export function isThemeID(value: string): boolean {
  return value.trim().length > 0 && !value.includes("\0");
}

export function isScope(value: unknown): boolean {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const scope = value as Record<string, unknown>;
  const fields: Record<string, string[]> = {
    global: ["kind"], device: ["kind"], theme: ["kind", "themeID"],
    domain: ["kind", "host", "psl"], host: ["kind", "host"],
    section: ["kind", "host", "path"], page: ["kind", "host", "path"],
  };
  const kind = scope.kind;
  if (typeof kind !== "string" || !Object.hasOwn(fields, kind)) return false;
  const keys = fields[kind];
  if (!keys || !hasExactKeys(scope, keys)) return false;
  if ("host" in scope && (typeof scope.host !== "string" || !isCanonicalHost(scope.host))) return false;
  if ("path" in scope && (typeof scope.path !== "string" || !isSerializedPath(scope.path))) return false;
  if ("themeID" in scope && (typeof scope.themeID !== "string" || !isThemeID(scope.themeID))) return false;
  if (scope.kind !== "domain") return true;
  const host = scope.host as string;
  const labels = (host.endsWith(".") ? host.slice(0, -1) : host).split(".");
  return scope.psl === "tldts-7.6.4" && !host.startsWith("[") && labels.length >= 2 &&
    !/^\d+$/.test(labels[labels.length - 1]);
}

/** Matches the JSON primitives accepted by Swift's PreferenceValue decoder. */
function isPreferenceValue(value: unknown): boolean {
  return value === null || typeof value === "string" || typeof value === "boolean" ||
    (typeof value === "number" && Number.isFinite(value));
}

function isPreferenceOperation(value: unknown): boolean {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const operation = value as Record<string, unknown>;
  if (!hasExactKeys(operation, ["version", "operationID", "baseRevision", "target", "action", "edits"]) ||
      !isSwiftInteger(operation.version) || typeof operation.operationID !== "string" ||
      !isSwiftInteger(operation.baseRevision) ||
      (operation.action !== "edit" && operation.action !== "delete")) return false;
  const target = operation.target;
  if (!target || typeof target !== "object" || Array.isArray(target)) return false;
  const targetRecord = target as Record<string, unknown>;
  if (!hasExactKeys(targetRecord, ["scope", "expected"]) || !isScope(targetRecord.scope) ||
      (targetRecord.expected !== null && typeof targetRecord.expected !== "string")) return false;
  const edits = operation.edits;
  if (!edits || typeof edits !== "object" || Array.isArray(edits)) return false;
  return Object.values(edits).every(isPreferenceValue);
}

/** Checks envelope types, negotiates the version, then validates the selected operation shape. */
export function validateMessage(value: unknown): Message {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("invalid-request");
  const message = value as Record<string, unknown>;
  const allowed = new Set(["version", "requestID", "operation", "scope", "preference"]);
  if (Object.keys(message).some(key => !allowed.has(key)) ||
      !isSwiftInteger(message.version) || typeof message.requestID !== "string" || message.requestID.length === 0 ||
      typeof message.operation !== "string") throw new Error("invalid-request");
  if (message.version !== 1) throw new Error("unsupported-version");
  if (message.operation === "read") {
    if (!("scope" in message) || !isScope(message.scope) ||
        ("preference" in message && message.preference !== null && message.preference !== undefined)) throw new Error("invalid-request");
  } else if (message.operation === "savePopup") {
    if (!hasExactKeys(message, ["version", "requestID", "operation", "preference"]) ||
        !isPreferenceOperation(message.preference)) throw new Error("invalid-request");
  } else if (message.operation === "apply") {
    if (!("preference" in message) || !isPreferenceOperation(message.preference) ||
        ("scope" in message && message.scope !== null && message.scope !== undefined)) throw new Error("invalid-request");
  } else if (message.operation === "access" &&
      (("scope" in message && message.scope !== null && message.scope !== undefined) ||
       ("preference" in message && message.preference !== null && message.preference !== undefined))) {
    throw new Error("invalid-request");
  } else if (message.operation !== "access") {
    throw new Error("unsupported-operation");
  }
  return message as Message;
}

export function failure(requestID: string, error: string): Reply {
  return { version: 1, requestID, status: "failure", error };
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function isNativeAccessReply(value: Record<string, unknown>): value is NativeAccessReply {
  const common = ["version", "requestID", "revision", "status"];
  if (value.version !== 3 || typeof value.requestID !== "string" || !uuidPattern.test(value.requestID) ||
      !Number.isSafeInteger(value.revision) || (value.revision as number) < 0 ||
      !["valid", "inactive", "unknown", "refreshing"].includes(String(value.status))) return false;
  if (value.status !== "valid") return hasExactKeys(value, common);
  if (!hasExactKeys(value, [...common, "evidence"]) ||
      !value.evidence || typeof value.evidence !== "object" || Array.isArray(value.evidence)) return false;
  const evidence = value.evidence as Record<string, unknown>;
  if (!hasExactKeys(evidence, ["validity"]) ||
      !evidence.validity || typeof evidence.validity !== "object" || Array.isArray(evidence.validity)) return false;
  const validity = evidence.validity as Record<string, unknown>;
  if (validity.kind === "finite") {
    return hasExactKeys(validity, ["kind", "validUntil"]) && typeof validity.validUntil === "number" &&
      Number.isFinite(validity.validUntil);
  }
  return validity.kind === "nonExpiring" && hasExactKeys(validity, ["kind"]);
}

function isSnapshot(value: unknown): boolean {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const snapshot = value as Record<string, unknown>;
  return !Object.keys(snapshot).some(key => !["version", "operationID", "revision", "scope", "incarnation", "fields"].includes(key)) &&
    isSwiftInteger(snapshot.version) && Number.isSafeInteger(snapshot.revision) &&
    (snapshot.revision as number) >= 0 && isScope(snapshot.scope) &&
    (!("incarnation" in snapshot) || snapshot.incarnation === null || typeof snapshot.incarnation === "string") &&
    !!snapshot.fields && typeof snapshot.fields === "object" && !Array.isArray(snapshot.fields) &&
    Object.values(snapshot.fields as Record<string, unknown>).every(isPreferenceValue) &&
    (!("operationID" in snapshot) || snapshot.operationID === null || typeof snapshot.operationID === "string");
}

/** Forwards every valid request to native and checks version and correlation on its reply. */
export async function dispatch(value: unknown, nativePort: NativePort): Promise<Reply> {
  const requestID = value && typeof value === "object" && typeof (value as Record<string, unknown>).requestID === "string"
    ? (value as Record<string, string>).requestID : "";
  let message: Message;
  try { message = validateMessage(value); }
  catch (error) { return failure(requestID, error instanceof Error ? error.message : "invalid-request"); }
  try {
    const reply = await nativePort(message);
    if (!reply || typeof reply !== "object" || Array.isArray(reply)) return failure(message.requestID, "unavailable");
    const result = reply as Record<string, unknown>;
    if (result.requestID !== message.requestID) return failure(message.requestID, "correlation-mismatch");
    if (result.version === 3) {
      if (message.operation !== "access" || !isNativeAccessReply(result)) {
        return failure(message.requestID, "invalid-response");
      }
      return result;
    }
    if (result.version !== 1) return failure(message.requestID, "correlation-mismatch");
    if (result.status === "success") {
      if (Object.keys(result).some(key => !["version", "requestID", "status", "snapshot"].includes(key)) ||
          !isSnapshot(result.snapshot)) return failure(message.requestID, "invalid-response");
    } else if (result.status === "failure") {
      if (Object.keys(result).some(key => !["version", "requestID", "status", "error"].includes(key)) ||
          typeof result.error !== "string") return failure(message.requestID, "invalid-response");
    } else {
      return failure(message.requestID, "invalid-response");
    }
    return result as Reply;
  } catch {
    return failure(message.requestID, "unavailable");
  }
}

export interface NativeMessagingRuntime {
  readonly id: string;
  sendNativeMessage(application: string, message: Message): Promise<unknown>;
}

/** Reads native access and keeps overlapping replies in request and revision order. */
export function createNativeAccessReader(
  runtime: NativeMessagingRuntime,
  requestID: () => string,
): () => Promise<AccessResult> {
  const access = new NativeAccess();
  let currentRequestID: string | undefined;
  return async () => {
    const id = requestID();
    if (!access.beginRequest(id)) {
      currentRequestID = undefined;
      access.bridgeFailed();
      return access.result;
    }
    const normalizedID = id.toLowerCase();
    currentRequestID = normalizedID;
    const reply = await dispatch({version: 1, requestID: normalizedID, operation: "access"},
      message => runtime.sendNativeMessage(runtime.id, message));
    if (currentRequestID !== normalizedID) return access.result;
    if (reply.version === 3) access.observe(reply);
    else access.bridgeFailed();
    return access.result;
  };
}

/** Only a correlated native rejection can settle a write without a receipt. */
export const popupSaveRejected = Symbol("popupSaveRejected");

/** Each transport attempt has a fresh request ID. Retries keep the original preference operation. */
export function createPopupWriter(runtime: NativeMessagingRuntime) {
  return async (preference: unknown): Promise<unknown> => {
    const requestID = crypto.randomUUID();
    const reply = await dispatch({version: 1, operation: "savePopup", requestID, preference},
      message => runtime.sendNativeMessage(runtime.id, message));
    if (reply.version === 1 && reply.status === "success") return reply.snapshot;
    if (reply.version === 1 && ["target-changed", "stale-fields", "future-revision", "operation-id-reused",
      "invalid-scope", "invalid-operation"].includes(reply.error ?? "")) return popupSaveRejected;
    throw new Error("unavailable");
  };
}

export function createPauseEverywhereReader(
  runtime: NativeMessagingRuntime,
  requestID: () => string
): () => Promise<Reply> {
  return async () => {
    const reply = await dispatch({
      version: 1,
      requestID: requestID(),
      operation: "read",
      scope: { kind: "device" },
    }, message => runtime.sendNativeMessage(runtime.id, message));
    if (reply.version !== 1 || reply.status !== "success") return reply;

    // Dispatch has verified the generic snapshot; this consumer only accepts a device pause read.
    const snapshot = reply.snapshot as {
      version: number;
      scope: { kind: string };
      fields: Record<string, unknown>;
    };
    if (snapshot.version !== 1 || snapshot.scope.kind !== "device" || "operationID" in snapshot ||
        !Object.entries(snapshot.fields).every(([key, value]) => key === "paused" && typeof value === "boolean")) {
      return failure(reply.requestID, "invalid-response");
    }
    return reply;
  };
}

/** Converts a validated device pause read into its display value. */
export async function readPauseEverywhereValue(
  reader: (() => Promise<Reply>) | undefined,
): Promise<boolean|null> {
  if (!reader) return null;
  try {
    const reply = await reader();
    if (reply.version !== 1 || reply.status !== "success") return null;
    const snapshot = reply.snapshot as {fields?:Record<string,unknown>} | undefined;
    const paused = snapshot?.fields?.paused;
    return typeof paused === "boolean" ? paused : false;
  } catch {
    return null;
  }
}
