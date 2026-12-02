import {readFile} from "node:fs/promises";
import path from "node:path";
import {fileURLToPath} from "node:url";
import vm from "node:vm";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));

export async function loadClassicScript(relativePath, globals) {
    const filename = path.join(packageRoot, relativePath);
    const source = await readFile(filename, "utf8");
    const context = vm.createContext(globals);
    vm.runInContext(source, context, {filename});
    return context;
}

export function flushPopupWork() {
    return new Promise((resolve) => setImmediate(resolve));
}

export class FakeElement {
    constructor() {
        this.disabled = false;
        this.textContent = "";
        this.listeners = new Map();
    }

    addEventListener(type, listener) {
        this.listeners.set(type, listener);
    }

    async click() {
        if (this.disabled) {
            return;
        }
        const listener = this.listeners.get("click");
        if (listener) {
            await listener();
        }
    }
}
