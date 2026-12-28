// Writes Sources/Psst/Look.swift: how the list of threads looks, as the plugin Quiet Sidebar has it.
import { colors, look, providers } from "bb-plugin-quiet-sidebar/core";
import { writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const doc = "// Made by native/look.mjs (npm run look) from core/look.ts of the plugin Quiet Sidebar. Change it there.";
const color = (hex) => `Color(red: ${[1, 3, 5].map((at) => parseInt(hex.slice(at, at + 2), 16) / 255).map((part) => part.toFixed(4)).join(", green: ").replace(/, green: ([\d.]+)$/, ", blue: $1")})`;
export const file = fileURLToPath(new URL("Sources/Psst/Look.swift", import.meta.url));
export const swift = `${doc}
import SwiftUI

enum Look {
${Object.entries(look).map(([name, value]) => `    static let ${name}: ${name === "deepest" ? "Int" : name === "hold" || name === "turn" || name === "beat" ? "Double" : "CGFloat"} = ${value}`).join("\n")}

${Object.entries(colors).map(([name, hex]) => `    static let ${name} = ${color(hex)}`).join("\n")}

    /// The marks of the providers, as bb shows them, each on a square of \`box\`.
    static let marks: [Limits.Provider: (name: String, box: Int, mark: String)] = [
${Object.entries(providers).map(([name, { name: title, box, mark }]) => `        .${name}: (${JSON.stringify(title)}, ${box}, ${JSON.stringify(mark)}),`).join("\n")}
    ]
}
`;
if (process.argv[1] === fileURLToPath(import.meta.url)) writeFileSync(file, swift);
