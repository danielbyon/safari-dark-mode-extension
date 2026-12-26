import type { TabContext } from "./activation.ts";
export interface ReceiverAddress extends TabContext {
    frame: number;
    document: string;
    connection: string;
}
export function sameReceiver(a: ReceiverAddress, b: ReceiverAddress): boolean {
    return (
        a.profile === b.profile &&
        a.privateBrowsing === b.privateBrowsing &&
        a.tab === b.tab &&
        a.frame === b.frame &&
        a.document === b.document &&
        a.connection === b.connection
    );
}
