/** Versioned browser/native message shapes. Native code remains authoritative for access and persistence. */
export type Message = {
  version: number;
  requestID: string;
  operation: string;
  scope?: unknown;
  preference?: unknown;
};
export type Reply = {
  version: number;
  requestID: string;
  status: "success" | "failure";
  snapshot?: unknown;
  error?: string;
};
export type NativePort = (message: Message) => Promise<unknown>;

/** Validates only the outer envelope; the native contract validates canonical scopes and operations. */
export function validateMessage(value: unknown): Message {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("invalid-request");
  const message = value as Record<string, unknown>;
  const allowed = new Set(["version", "requestID", "operation", "scope", "preference"]);
  if (Object.keys(message).some(key => !allowed.has(key)) ||
      !Number.isInteger(message.version) || typeof message.requestID !== "string" || message.requestID.length === 0 ||
      typeof message.operation !== "string") throw new Error("invalid-request");
  if (message.operation === "read") {
    if (!("scope" in message) || message.scope === null || message.scope === undefined ||
        ("preference" in message && message.preference !== null && message.preference !== undefined)) throw new Error("invalid-request");
  } else if (message.operation === "apply") {
    if (!("preference" in message) || message.preference === null || message.preference === undefined ||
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

function isSnapshot(value: unknown): boolean {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const snapshot = value as Record<string, unknown>;
  return !Object.keys(snapshot).some(key => !["version", "operationID", "revision", "scope", "incarnation", "fields"].includes(key)) &&
    Number.isInteger(snapshot.version) && Number.isSafeInteger(snapshot.revision) &&
    (snapshot.revision as number) >= 0 && !!snapshot.scope && typeof snapshot.scope === "object" &&
    !Array.isArray(snapshot.scope) && (snapshot.incarnation === null || typeof snapshot.incarnation === "string") &&
    !!snapshot.fields && typeof snapshot.fields === "object" && !Array.isArray(snapshot.fields) &&
    (!("operationID" in snapshot) || typeof snapshot.operationID === "string");
}

/** Forwards every valid request to native and checks version and correlation on its reply. */
export async function dispatch(value: unknown, nativePort: NativePort): Promise<Reply> {
  const requestID = value && typeof value === "object" && typeof (value as Record<string, unknown>).requestID === "string"
    ? (value as Record<string, string>).requestID : "";
  let message: Message;
  try { message = validateMessage(value); }
  catch (error) { return failure(requestID, error instanceof Error ? error.message : "invalid-request"); }
  if (message.version !== 1) return failure(message.requestID, "unsupported-version");
  try {
    const reply = await nativePort(message);
    if (!reply || typeof reply !== "object" || Array.isArray(reply)) return failure(message.requestID, "unavailable");
    const result = reply as Record<string, unknown>;
    if (result.version !== 1 || result.requestID !== message.requestID) return failure(message.requestID, "correlation-mismatch");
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
