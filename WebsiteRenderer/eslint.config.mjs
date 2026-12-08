export default [
    {
        files: ["scripts/**/*.js", "scripts/**/*.mjs", "tests/**/*.mjs"],
        languageOptions: {
            ecmaVersion: "latest",
            globals: {
                DarkReader: "readonly",
                browser: "readonly",
                Buffer: "readonly",
                document: "readonly",
                globalThis: "readonly",
                process: "readonly",
                setImmediate: "readonly",
                URL: "readonly",
                URLSearchParams: "readonly",
                console: "readonly",
            },
            sourceType: "module",
        },
        rules: {
            "no-constant-condition": "error",
            "no-dupe-keys": "error",
            "no-undef": "error",
            "no-unreachable": "error",
            "no-unused-vars": ["error", {"argsIgnorePattern": "^_"}],
        },
    },
];
