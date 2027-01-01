import { readFileSync } from "node:fs";
import { registerHooks, stripTypeScriptTypes } from "node:module";
import { fileURLToPath } from "node:url";

// The cores of Quiet Sidebar and of Quiet Home come as TypeScript, and below node_modules Node leaves the types in.
registerHooks({
  load(url, context, next) {
    if (!/\/node_modules\/bb-plugin-quiet-(?:sidebar|home)\/.*\.ts$/.test(url)) return next(url, context);
    return { format: "module", source: stripTypeScriptTypes(readFileSync(fileURLToPath(url), "utf8")), shortCircuit: true };
  },
});
