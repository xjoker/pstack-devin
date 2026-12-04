#!/usr/bin/env node
// Reads tools/devin/forks.json, the ledger of every path where this fork
// differs from upstream, keyed by repo-relative path. A key ending in "/"
// covers files the fork adds under that directory. Each entry has a `kind`
// (`layer`: the Devin or Antigravity layer; `policy`: an own customization),
// a `change` (`add`, `modify`, or `delete`), and a one-sentence `why`.
//
//   forks.mjs check <base>
//     Fails on any difference from <base> (upstream's merge base) the ledger
//     does not declare, on a difference whose kind of change the ledger
//     states otherwise, and on an entry that no longer matches a difference.
//
//   forks.mjs review <prev> <new> <mine>
//     For a sync from upstream <prev> to <new>, lists each fork upstream
//     touched in that range (a conflict, a clean merge, or a path upstream now
//     adds too), with its why and the commands for each decision. <mine> is
//     this fork's main before the merge.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";

const LEDGER = "tools/devin/forks.json";
const KINDS = ["layer", "policy"];
const CHANGES = { A: "add", M: "modify", D: "delete" };
const git = (...args) =>
  execFileSync("git", args, { encoding: "utf8", maxBuffer: 1 << 26 });
const lines = (s) => s.split("\n").filter(Boolean);
const die = (msg) => {
  console.log(msg);
  process.exit(1);
};

function loadLedger() {
  const ledger = JSON.parse(readFileSync(LEDGER, "utf8"));
  const bad = [];
  for (const [path, e] of Object.entries(ledger)) {
    const keys = Object.keys(e).sort().join(",");
    if (keys !== "change,kind,why")
      bad.push(`${path}: want exactly kind, change, why; got ${keys}`);
    else if (!KINDS.includes(e.kind))
      bad.push(`${path}: kind ${e.kind}, want ${KINDS.join(" or ")}`);
    else if (!Object.values(CHANGES).includes(e.change))
      bad.push(`${path}: change ${e.change}, want add, modify or delete`);
    else if (path.endsWith("/") && e.change !== "add")
      bad.push(`${path}: a directory entry covers added files only`);
    else if (typeof e.why !== "string" || !e.why.trim())
      bad.push(`${path}: why is empty`);
  }
  if (bad.length) die(`${LEDGER}: ${bad.join("; ")}`);
  return ledger;
}

const entryFor = (ledger, path) =>
  ledger[path]
    ? path
    : Object.keys(ledger).find((k) => k.endsWith("/") && path.startsWith(k));

function check(base) {
  const ledger = loadLedger();
  const diffs = [
    ...lines(git("diff", "--name-status", "--no-renames", base)).map((l) =>
      l.split("\t"),
    ),
    ...lines(git("ls-files", "--others", "--exclude-standard")).map((f) => [
      "A",
      f,
    ]),
  ];
  const used = new Set();
  const problems = [];
  for (const [st, path] of diffs) {
    const change = CHANGES[st[0]] ?? st;
    const key = entryFor(ledger, path);
    if (!key) {
      problems.push(
        `undeclared ${change} ${path}: declare it in ${LEDGER} (kind, change, why), or restore upstream's`,
      );
      continue;
    }
    used.add(key);
    if (ledger[key].change !== change)
      problems.push(
        `${path}: the ledger says ${ledger[key].change}, the tree shows ${change}` +
          (change === "modify"
            ? " (upstream now has this path too: decide, then fix the entry)"
            : ""),
      );
  }
  for (const key of Object.keys(ledger))
    if (!used.has(key))
      problems.push(
        `${key} matches upstream now: delete its ${LEDGER} entry, or restore the fork's change`,
      );
  if (problems.length) die(problems.join("\n"));
}

function review(prev, next, mine) {
  const ledger = loadLedger();
  const unmerged = new Set(
    lines(git("diff", "--name-only", "--diff-filter=U")),
  );
  const touched = (path) => {
    try {
      git("diff", "--quiet", prev, next, "--", path);
      return false;
    } catch {
      return true;
    }
  };
  const out = [];
  let untouched = 0;
  for (const [key, e] of Object.entries(ledger)) {
    // An added path upstream now has too, or an edited/deleted path upstream changed.
    const paths =
      e.change === "add"
        ? lines(git("ls-tree", "-r", "--name-only", next, "--", key))
        : touched(key)
          ? [key]
          : [];
    if (!paths.length) {
      untouched++;
      continue;
    }
    for (const path of paths) {
      const state = unmerged.has(path)
        ? "CONFLICT"
        : e.change === "add"
          ? "COLLISION"
          : "MERGED";
      const stat =
        git("diff", "--shortstat", prev, next, "--", path).trim() ||
        "added upstream";
      out.push(
        `${state} ${path}  [${e.kind}, ${e.change}]`,
        `  why:      ${e.why}`,
        `  upstream: ${stat}  (git diff ${short(prev)} ${short(next)} -- ${path})`,
        state === "MERGED"
          ? `  keep the merge:  nothing to do; read the merged file against the why`
          : `  merge both:      edit ${path} to keep upstream's change and yours`,
        `  keep yours:      git checkout ${short(mine)} -- ${path}`,
        `  take upstream:   git checkout ${short(next)} -- ${path}, then delete its ${LEDGER} entry`,
        "",
      );
    }
  }
  for (const path of unmerged)
    if (!entryFor(ledger, path))
      out.push(
        `CONFLICT ${path}  [undeclared]`,
        `  An edit outside the ledger leaked into an upstream file: take upstream's (git checkout ${short(next)} -- ${path})`,
        `  and move the edit into a file of its own, or declare it in ${LEDGER}.`,
        "",
      );
  console.log(
    out.length
      ? `Forks upstream touched in ${short(prev)}..${short(next)}:\n\n${out.join("\n")}`
      : "No fork touched upstream in this range.",
  );
  console.log(
    `${untouched} other fork entries untouched upstream; kept as they are.`,
  );
}

const short = (ref) => git("rev-parse", "--short", ref).trim();

const [cmd, ...args] = process.argv.slice(2);
if (cmd === "check" && args.length === 1) check(args[0]);
else if (cmd === "review" && args.length === 3) review(...args);
else {
  console.error(
    "usage: forks.mjs check <base> | forks.mjs review <prev> <new> <mine>",
  );
  process.exit(2);
}
