// Writes what the window has from the two plugins beside it: how the list of threads looks, from Quiet Sidebar, and how the
// field looks and what it says, from Quiet Input. So both look and read the same in bb and in the notch.
import * as field from "bb-plugin-quiet-input/core";
import { colors, look, providers, signs, sorting } from "bb-plugin-quiet-sidebar/core";
import { writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { monochromeIcons } from "../lib/settings.ts";

const made = (from) => `// Made by native/look.mjs (npm run look) from ${from}. Change it there.`;
const words = JSON.stringify;
const color = (hex) => `Color(red: ${[1, 3, 5].map((at) => parseInt(hex.slice(at, at + 2), 16) / 255).map((part) => part.toFixed(4)).join(", green: ").replace(/, green: ([\d.]+)$/, ", blue: $1")})`;
const numbers = (all, type = () => "CGFloat") => Object.entries(all).map(([name, value]) => `    static let ${name}: ${type(name)} = ${value}`).join("\n");
const cases = (all, one) => Object.entries(all).map(([name, value]) => `        case .${name}: ${one(value, name)}`).join("\n");
const table = (all) => `[\n${Object.entries(all).map(([name, value]) => `        ${words(name)}: ${words(value)},`).join("\n")}\n    ]`;

/** A line of an SVG as Core Graphics takes it: where it begins, and then three points for every curve. Its arcs are parts of a circle. */
export function curves(line) {
  const parts = line.match(/[a-z]|-?(?:\d+\.?\d*|\.\d+)/gi), out = [];
  let x = 0, y = 0, way = "";
  const next = (from = 0) => from + Number(parts.shift());
  const to = (...points) => { out.push(...points); [x, y] = points.slice(-2); };
  while (parts.length) {
    if (/[a-z]/i.test(parts[0])) way = parts.shift();
    const own = way === way.toLowerCase(), [left, top] = own ? [x, y] : [0, 0];
    if (/m/i.test(way)) to(next(left), next(top));
    else if (/c/i.test(way)) to(next(left), next(top), next(left), next(top), next(left), next(top));
    else if (/v/i.test(way)) { const end = next(top); to(x, y + (end - y) / 3, x, y + ((end - y) * 2) / 3, x, end); }
    else if (/a/i.test(way)) {
      const radius = next(), [, , large, sweep] = [next(), next(), next(), next()], [x1, y1, x2, y2] = [x, y, next(left), next(top)];
      // Its middle lies on the line between the two others, at the side that the flags say.
      const half = Math.hypot(x2 - x1, y2 - y1) / 2, off = Math.sqrt(Math.max(0, radius ** 2 - half ** 2)) * (large === sweep ? 1 : -1);
      const cx = (x1 + x2) / 2 + (off * (y2 - y1)) / (2 * half), cy = (y1 + y2) / 2 - (off * (x2 - x1)) / (2 * half);
      const start = Math.atan2(y1 - cy, x1 - cx), full = Math.atan2(y2 - cy, x2 - cx) - start, angle = sweep ? (full + 4 * Math.PI) % (2 * Math.PI) : -((4 * Math.PI - full) % (2 * Math.PI));
      const steps = Math.ceil(Math.abs(angle) / (Math.PI / 2)), step = angle / steps, reach = (4 / 3) * Math.tan(step / 4) * radius;
      for (let at = 0; at < steps; at++) {
        const [a, b] = [start + at * step, start + (at + 1) * step], [ax, ay, bx, by] = [cx + radius * Math.cos(a), cy + radius * Math.sin(a), cx + radius * Math.cos(b), cy + radius * Math.sin(b)];
        to(ax - reach * Math.sin(a), ay + reach * Math.cos(a), bx + reach * Math.sin(b), by - reach * Math.cos(b), bx, by);
      }
    } else throw new Error(`No way to draw “${way}”`);
  }
  return `[${out.map((one) => Number(one.toFixed(3))).join(", ")}]`;
}

const sidebar = `${made("core/look.ts, core/signs.ts and core/arrange.ts of the plugin Quiet Sidebar")}
import SwiftUI

enum Look {
${numbers(look, (name) => (["preview", "helpers", "deepest"].includes(name) ? "Int" : name === "hold" || name === "turn" || name === "beat" ? "Double" : "CGFloat"))}

${Object.entries(colors).map(([name, hex]) => `    static let ${name} = ${color(hex)}`).join("\n")}

    /// The two orders of the list.
    static let sorting = (about: ${words(sorting.description)}, recent: ${words(sorting.names.recent)}, stable: ${words(sorting.names.stable)})

    /// The marks of the providers, as bb shows them, each on a square of \`box\`.
    static let marks: [Limits.Provider: (name: String, box: Int, mark: String)] = [
${Object.entries(providers).map(([name, { name: title, box, mark }]) => `        .${name}: (${words(title)}, ${box}, ${words(mark)}),`).join("\n")}
    ]
}

/// A thread without its colour: one dot and one line in a square of \`box\`, measured from its middle.
enum Signs {
${numbers(Object.fromEntries(["box", "line", "dot", "foot", "ring", "arc", "turn", "orbit", "grey", "calm"].map((name) => [name, signs[name]])), (name) => (name === "turn" ? "Double" : "CGFloat"))}
    static let bright = ${color(signs.bright[1])}
    /// The share of the dot in each status.
    static let size: [ThreadStatus: CGFloat] = [${Object.entries(signs.size).map(([name, share]) => `.${name}: ${share}`).join(", ")}]
    /// Where the line begins, and then three points for every curve.
    static let needs: [CGFloat] = ${curves(signs.needs)}
    static let failed: [CGFloat] = ${curves(signs.failed)}
    static let setting = (name: ${words(monochromeIcons.label)}, about: ${words(monochromeIcons.description)})
}
`;

const signed = (one) => words(field.SIGNS[one][0]);
const does = ({ name, sign, about }) => `(name: ${words(name)}, ${sign ? `sign: ${signed(sign)}, ` : ""}about: ${words(about)})`;
// The notch is dark, always.
const shades = `${made("core/look.ts, core/signs.ts, core/beside.ts, core/queue.ts, core/results.ts, core/origin.ts, core/plus.ts, core/ways.ts, core/machines.ts and core/folders.ts of the plugin Quiet Input")}
import SwiftUI

/// White in several strengths, and a tint only for what means something.
enum Ink {
${Object.entries(field.inks).map(([name, share]) => `    static let ${name} = Color.white.opacity(${share})`).join("\n")}

${Object.entries(field.tints).map(([name, [, dark]]) => `    static let ${name} = ${color(dark)}`).join("\n")}
}

/// The messages that wait: the sign of their button, and all that is said of them.
enum Waits {
    static let sign = ${signed("waits")}
    static let sendNow = ${does(field.queueWords.send.now)}, sendReady = ${does(field.queueWords.send.ready)}
    static let edit = ${does(field.queueWords.edit)}, delete = ${does(field.queueWords.delete)}, leave = ${does(field.queueWords.leave)}
${Object.entries(field.queueWords).filter(([, one]) => typeof one === "string").map(([name, text]) => `    static let ${name} = ${words(text)}`).join("\n")}
}

/// What goes on beside the agent of a chat, in the order of the buttons in the field.
enum Beside: String, Decodable, CaseIterable {
    case ${Object.keys(field.kinds).join(", ")}
    /// What stands above the list of a kind.
    var name: String {
        switch self {
${cases(field.kinds, words)}
        }
    }
    /// Nil: the light that goes round the dot of such a thread.
    var sign: String? {
        switch self {
${cases(field.kindSigns, (sign) => (sign ? signed(sign) : "nil"))}
        }
    }
    static let stop = (name: ${words(field.stopWords.name)}, about: ${words(field.stopWords.about)}), stopping = ${words(field.stopWords.stopping)}
}

/// What has come of a chat in its project: the files that have changed, and its pull request. Their buttons come after those of what goes
/// on and of what waits.
enum Outcome: String, CaseIterable {
    case ${Object.keys(field.results).join(", ")}
    var name: String {
        switch self {
${cases(field.results, words)}
        }
    }
    /// It is there only when it is wanted.
    var setting: (name: String, info: String) {
        switch self {
${cases(field.resultSettings, ({ label, description }) => `(${words(label)}, ${words(description)})`)}
        }
    }
    static let changesSign = ${signed(field.resultSigns.changes)}, outSign = ${signed(field.outSign)}
    /// macOS has no sign for it. Lines on a square of 16.
    static let pullSign = ${words(field.OWN[field.resultSigns.pull])}
    /// Where not all buttons have room, the last one has the rest behind it.
    static let rest = (name: ${words(field.restName)}, sign: ${signed(field.restSign)})
}

/// What can be done with a pull request.
enum PullAct: String, Decodable {
    case ${Object.keys(field.pullActs).join(", ")}
    var name: String {
        switch self {
${cases(field.pullActs, ({ name }) => words(name))}
        }
    }
    var going: String {
        switch self {
${cases(field.pullActs, ({ going }) => words(going))}
        }
    }
}

/// The thread that a chat has come from.
struct Origin: Decodable, Equatable {
    enum Kind: String, Decodable { case ${Object.keys(field.originWords).join(", ")} }
    let id: String, kind: Kind
    var words: String {
        switch kind {
${cases(field.originWords, words)}
        }
    }
    /// A parent needs none here: it stands before the name, as the folder of a file does.
    var sign: String? { kind == .fork ? ${signed(field.originSigns.fork)} : nil }
}

/// What the plus offers to add to a message, in this order.
enum Plus: String, Decodable, CaseIterable {
    case ${Object.keys(field.plusItems).join(", ")}
    static let about = ${words(field.plusName)}
    var name: String {
        switch self {
${cases(field.plusItems, ({ name }) => words(name))}
        }
    }
    var symbol: String {
        switch self {
${cases(field.plusItems, ({ sign }) => signed(sign))}
        }
    }
}

/// Where a thread works, for whoever has several machines in bb.
enum Machines {
    static let name = ${words(field.machineWords.name)}, off = ${words(field.machineWords.off)}, none = ${words(field.machineWords.none)}, missing = ${words(field.machineWords.missing)}
    static let signs = ${table(Object.fromEntries(["laptop", "desktop", "server", "cloud"].map((kind) => [kind, field.SIGNS[field.machineSign({ kind })][0]])))}
}

/// The signs at the upper end of the menu of models: Fast mode and the context.
enum Marks {
${numbers(field.marks)}
    static let fast = ${words(field.SIGNS[field.fastSigns.on][0])}, usual = ${words(field.SIGNS[field.fastSigns.off][0])}
}

/// Where a message goes while the agent is at work: behind its turn, or right into it.
enum Way {
    case ${Object.keys(field.ways).join(", ")}
    var name: String {
        switch self {
${cases(field.ways, ({ name }) => words(name))}
        }
    }
    var about: String {
        switch self {
${cases(field.ways, ({ about }) => words(about))}
        }
    }
    var symbol: String {
        switch self {
${cases(field.ways, ({ sign }) => words(field.SIGNS[sign][0]))}
        }
    }
}

/// The model that reads the words, and Enter, which waits for it or not.
enum Reading {
    static let smart = (name: ${words(field.smartReading.label)}, about: ${words(field.smartReading.description)})
    static let atOnce = (name: ${words(field.atOnce.label)}, about: ${words(field.atOnce.description)})
}

/// What makes a project: a name, or a folder that is there already.
enum Makes {
    static let new = ${words(field.folderWords.make)}, choose = ${words(field.folderWords.choose)}, there = ${words(field.folderWords.there)}
}

/// Send, under a button that stays down.
enum Held {
${numbers(field.held, (name) => (name === "after" ? "Double" : "CGFloat"))}
}
`;

const agents = new Set([...Object.keys(field.agentNames), ...Object.keys(field.modesSaid).map((one) => one.split(" ")[0])]);
const allowed = Object.fromEntries([...agents].flatMap((agent) => field.MODES.map((mode) => [`${agent} ${mode}`, field.modeAbout(mode, agent), field.modesInGeneral[mode]])).filter(([, own, general]) => own !== general));
const said = `${made("core/mode.ts and core/tiers.ts of the plugin Quiet Input")}

public enum Said {
    static let modes = ${table(field.modeName)}
    /// What a mode comes to with an agent, by both of their names. Of the others only the general is known.
    static let allowed = ${table(allowed)}
    static let inGeneral = ${table(field.modesInGeneral)}
    /// What bb calls the levels of effort, where that is not their own name.
    public static let efforts = ${table(field.effortNames)}
    static let usualTier = ${words(field.USUAL)}, usualSpeed = ${words(field.usualName)}
}
`;

const at = (path) => fileURLToPath(new URL(path, import.meta.url));
export const files = [[at("Sources/Psst/Look.swift"), sidebar], [at("Sources/Psst/Field.swift"), shades], [at("Sources/PsstCore/Said.swift"), said]];
if (process.argv[1] === fileURLToPath(import.meta.url)) for (const [file, swift] of files) writeFileSync(file, swift);
