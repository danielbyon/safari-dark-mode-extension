export * from "../../../../SafariWebExtension/Resources/src/shared/receiver.ts";
import { deliverResolvedPreferences, type DocumentReceiver, type PreferenceDeliveryContext, type PreferenceRead } from "../../../../SafariWebExtension/Resources/src/shared/receiver.ts";
import { evaluate } from "./resolver.ts";
/** Resolve a read tied to this receiver’s current request and document. */
export function deliverCommittedPreferences(
    receiver: DocumentReceiver,
    context: PreferenceDeliveryContext,
    read: PreferenceRead,
): boolean {
    if (!receiver.isCurrentDelivery(context)) return false;
    try {
        if (read === null || typeof read !== "object" ||
            (read.status !== "committed" && read.status !== "unavailable")) {
            receiver.disconnect();
            return false;
        }
        if (read.status === "unavailable") {
            receiver.disconnect();
            return false;
        }
        const resolved: unknown = evaluate({ op: "render", source: "committed", url: context.topLevelURL, saved: read.snapshot });
        return deliverResolvedPreferences(receiver, context, resolved);
    } catch {
        receiver.disconnect();
        return false;
    }
}
