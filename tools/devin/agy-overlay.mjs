#!/usr/bin/env node
// Applies the fork's Antigravity layer to a staged copy of the plugin:
// renames pstack's swarm skill to pstack-swarm, since Antigravity names skills
// by frontmatter and ships its own `swarm` (DEVIN.md A1), lets the SessionStart
// hook inject sheet lines that name concrete model IDs, and say so in its note
// on ignored roles, since agents cannot read the sheet (A5), and appends agy-overlay.md to that copy's agy-tools.md.
// Reruns converge. Exits non-zero when upstream's text no longer has an anchor
// this relies on.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = process.argv[2];
if (!root) {
  console.error("usage: agy-overlay.mjs <staged plugin dir>");
  process.exit(2);
}

const overlay = readFileSync(join(dirname(fileURLToPath(import.meta.url)), "agy-overlay.md"), "utf8");
const MARK = overlay.split("\n").find((l) => l.startsWith("## "));

// [file, [from, to], ...]: each `from` must be present unless `to` already is.
const edits = [
  [
    "skills/swarm/SKILL.md",
    [/^name: swarm$/m, "name: pstack-swarm"],
    [/Use for \/swarm,/, "Use for /pstack-swarm,"],
  ],
  [
    "hooks/agy-context.awk",
    // The ID charset keeps sheet text that is not a model ID out of the injected JSON.
    [/id == "flash" \|\| id == "pro"$/m, 'id == "flash" || id == "pro" || id ~ /^[a-z0-9][a-z0-9._-]*$/'],
  ],
  [
    // The note naming ignored roles lists what the widened check accepts.
    "hooks/session-start-agy-ignored.md",
    [/`flash`, or `pro`\./, "`flash`, `pro`, or a lowercase model ID such as `claude-opus-5-5`."],
  ],
];

const problems = [];
for (const [file, ...pairs] of edits) {
  const path = join(root, file);
  let text = readFileSync(path, "utf8");
  for (const [from, to] of pairs) {
    if (from.test(text)) text = text.replace(from, to);
    else if (!text.includes(to)) problems.push(`${file}: no match for ${from}`);
  }
  writeFileSync(path, text);
}

const mapping = join(root, "skills/poteto-mode/references/agy-tools.md");
const current = readFileSync(mapping, "utf8");
if (!current.includes(MARK)) writeFileSync(mapping, current.replace(/\n*$/, "\n") + overlay);

if (problems.length) {
  console.error(`agy-overlay: upstream text moved; update tools/devin/agy-overlay.mjs\n  ${problems.join("\n  ")}`);
  process.exit(1);
}
