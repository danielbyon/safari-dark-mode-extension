import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";

const root = fileURLToPath(new URL(".", import.meta.url));
const notice = file => readFile(new URL(`node_modules/${file}`, import.meta.url), "utf8");
const [tldtsLicense, esbuildLicense] = await Promise.all([notice("tldts/LICENSE"), notice("esbuild/LICENSE.md")]);

// Keep the license notices with the single file that the native sample loads offline.
const notices = [
    "tldts and tldts-core, versions 7.6.4 and 6.1.86 (MIT)",
    "https://github.com/remusao/tldts/tree/39ced1a59e7633b48323fcc93d414e75a76fa7f3",
    "https://github.com/remusao/tldts/tree/94251baa0e4ee46df6fd06fcd3749fcdf9b14ebc",
    tldtsLicense.trim(),
    "Public Suffix List data is available under the Mozilla Public License 2.0.",
    "https://mozilla.org/MPL/2.0/",
    "https://github.com/publicsuffix/list/blob/a41d76414645d0089818616ea680f45238f35c83/public_suffix_list.dat",
    "https://github.com/publicsuffix/list/blob/54ed390e7c41b363942c07a19b8d456d4ca6aa13/public_suffix_list.dat",
    "esbuild runtime helpers", esbuildLicense.trim()
];

await build({
    absWorkingDir: root,
    stdin: {
        contents: 'import { evaluate } from "./src/resolver.ts"; globalThis.PreferenceResolver = Object.freeze({ evaluate });',
        resolveDir: root, sourcefile: "preference-resolver.ts", loader: "ts",
    },
    outfile: "dist/resolver.js", bundle: true, format: "iife", platform: "browser",
    target: "es2022", minify: true, charset: "ascii", legalComments: "inline",
    banner: { js: `/*!\n${notices.join("\n\n")}\n*/` },
});

// The bounded WebKit fixture exercises the same receiver that grants preview authority.
await build({
    absWorkingDir: root,
    entryPoints: ["src/receiver.ts"],
    outfile: "dist/appearance-receiver.js",
    bundle: true,
    format: "iife",
    globalName: "PreferenceReceiver",
    platform: "browser",
    target: "es2022",
    minify: true,
    charset: "ascii",
    legalComments: "inline",
    banner: { js: `/*!\n${notices.join("\n\n")}\n*/` },
});
