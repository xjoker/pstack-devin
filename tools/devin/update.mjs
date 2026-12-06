#!/usr/bin/env bun
// The fork's refresh tool on macOS, Linux, and Windows, with bun as its only
// runtime. Git and each harness's own CLI do the work; check.sh runs under sh,
// which Git for Windows ships. Run it with -h for the modes.
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, isAbsolute, join, resolve } from "node:path";

const USAGE = `usage:
  bun tools/devin/update.mjs [tag] [-y]
      Merge upstream's latest release (or tag), check, push main after a yes
      (-y pushes without asking), update every local install, and run the
      end-to-end check.
  bun tools/devin/update.mjs sync [tag]
      Merge upstream main (or tag) and check. Never pushes.
  bun tools/devin/update.mjs install [-n] [claude codex opencode agy devin]
      Update the local installs from origin; -n prints the steps only.
It stops where a person decides: a merge conflict (exit 1), the Devin audit
(exit 3), or the push (exit 2). Every step reads the current state, so rerun
it after settling a stop.`;

const UPSTREAM = "michael-denyer/pstack-claude";
const MARKET = "pstack-claude"; // the marketplace name in .claude-plugin/marketplace.json, shared with upstream
const P = "plugins/pstack";
const WIN = process.platform === "win32";
const HOME = homedir();
const BUN = process.execPath;
const { env } = process;

const die = (msg, code = 1) => {
  console.error(`update.mjs: ${msg}`);
  process.exit(code);
};

// A .cmd or .bat shim runs through cmd.exe, quoted the way upstream's installer
// quotes it (installer/lib/steps.mjs).
const CMD_META = /([()\][%!^"`<>&|;, *?])/g;
const cmdEscape = (s) => s.replace(CMD_META, "^$1");
const shimArg = (a) => cmdEscape(`"${a.replace(/(\\*)"/g, '$1$1\\"').replace(/(\\*)$/, "$1$1")}"`);

function spawn(argv, { quiet = false, stdin = "inherit", env: e = env } = {}) {
  const [bin, ...args] = argv;
  const file = isAbsolute(bin) ? bin : (Bun.which(bin) ?? bin);
  const opts = { stdio: [stdin, quiet ? "pipe" : "inherit", quiet ? "pipe" : "inherit"], env: e, encoding: "utf8" };
  const r =
    WIN && /\.(cmd|bat)$/i.test(file)
      ? spawnSync([cmdEscape(file), ...args.map(shimArg)].join(" "), [], { ...opts, shell: true })
      : spawnSync(file, args, opts);
  return { ok: !r.error && r.status === 0, out: (r.stdout ?? "").trim(), err: (r.stderr ?? "").trim() };
}
const out = (argv, opts) => spawn(argv, { ...opts, quiet: true }).out;
function git(...args) {
  const r = spawn(["git", ...args], { quiet: true });
  if (!r.ok) throw new Error(`git ${args.join(" ")}: ${r.err || "failed"}`);
  return r.out;
}
const gitOk = (...args) => spawn(["git", ...args], { quiet: true }).ok;
const readJson = (f) => {
  try {
    return JSON.parse(readFileSync(f, "utf8"));
  } catch {
    return {};
  }
};
const ls = (d) => {
  try {
    return readdirSync(d);
  } catch {
    return [];
  }
};
const slug = (url) => url.replace(/^(https:\/\/github\.com\/|git@github\.com:)/, "").replace(/\.git$/, "");

// Network steps fail now and then (a dropped clone, a slow refetch). Each step
// converges from the state it finds, so running it again is safe.
function retry(label, fn, tries = 3) {
  for (let i = 1; ; i++) {
    try {
      return fn();
    } catch (e) {
      if (i === tries) throw e;
      console.log(`  ${label}: ${e.message}; retry ${i}/${tries - 1} in ${5 * i}s`);
      Bun.sleepSync(5000 * i);
    }
  }
}

// check.sh is POSIX sh. Git for Windows ships sh, often off PATH.
function sh() {
  const found = Bun.which("sh");
  if (found) return found;
  if (WIN) {
    const root = resolve(git("--exec-path"), "..", "..", "..");
    for (const f of [join(root, "usr", "bin", "sh.exe"), join(root, "bin", "sh.exe")]) if (existsSync(f)) return f;
  }
  die("check.sh needs sh; on Windows, install Git for Windows");
}
const check = (...flags) => spawn([sh(), "tools/devin/check.sh", ...flags]).ok;

// Inside a Devin agent shell the CLI reports "Not logged in"; with a clean
// environment it uses the stored login (DEVIN.md, F8).
const MAC_DEVIN = "/Applications/Devin.app/Contents/Resources/app/extensions/windsurf/devin/bin/devin";
const devinBin = () => Bun.which("devin") ?? (existsSync(MAC_DEVIN) ? MAC_DEVIN : null);
function devinEnv(D) {
  if (!WIN) return { HOME, PATH: "/usr/bin:/bin:/usr/sbin:/sbin", USER: env.USER ?? "", TERM: "xterm" };
  const keep = ["SystemRoot", "windir", "ComSpec", "PATHEXT", "USERPROFILE", "USERNAME", "HOMEDRIVE", "HOMEPATH", "APPDATA", "LOCALAPPDATA", "ProgramData", "TEMP", "TMP"];
  const base = Object.fromEntries(keep.filter((k) => env[k] !== undefined).map((k) => [k, env[k]]));
  return { ...base, PATH: [resolve(D, ".."), `${env.SystemRoot}\\System32`, env.SystemRoot].join(";") };
}

// ---- sync: merge an upstream revision into main and check the Devin layer

const REVIEW_PATHS = ["hooks", "hooks.json", "agents", "AGENTS.md", "rules", "skills/poteto-mode/SKILL.md", "skills/poteto-mode/references"];
const version = (rev) => JSON.parse(git("show", `${rev}:${P}/.claude-plugin/plugin.json`)).version;
const short = (rev) => git("rev-parse", "--short", rev);
const lastMerge = () => git("rev-list", "--first-parent", "--merges", "-n1", "HEAD");
const mergedFrom = (merge, rev) => merge !== "" && git("rev-parse", `${merge}^2`) === rev;
const merging = () => gitOk("rev-parse", "-q", "--verify", "MERGE_HEAD");
const review = (...revs) => spawn([BUN, "tools/devin/forks.mjs", "review", ...revs]);

function auditGate() {
  const D = devinBin();
  if (!D) return console.log("Devin is not installed here; skipping its audit gate.");
  const audited = /^Audited Devin CLI: (\S+)/m.exec(readFileSync("DEVIN.md", "utf8"))?.[1];
  const installed = out([D, "--version"], { env: devinEnv(D) }).split(/\s+/)[1];
  if (audited !== installed)
    die(`Devin ${installed} is installed, but DEVIN.md is audited against ${audited ?? "nothing"}. Run the devin-compat-audit skill first.`, 3);
}

function stampDevinVersion() {
  const f = `${P}/.devin-plugin/plugin.json`;
  const m = JSON.parse(readFileSync(f, "utf8"));
  const v = JSON.parse(readFileSync(`${P}/.claude-plugin/plugin.json`, "utf8")).version;
  if (m.version !== v) writeFileSync(f, JSON.stringify({ ...m, version: v }, null, 2) + "\n");
  git("add", f);
}

function sync(tag) {
  if (git("branch", "--show-current") !== "main") die("check out main first");
  if (merging()) die("a merge is in progress; resolve it, run git commit --no-edit, then rerun");
  if (git("status", "--porcelain") !== "") die("commit or stash local changes first");
  auditGate();

  if (!gitOk("remote", "get-url", "upstream")) git("remote", "add", "upstream", `https://github.com/${UPSTREAM}.git`);
  // upstream/main is always fetched: check.sh's containment gate measures the
  // Devin layer from its merge base.
  retry("fetch upstream", () => git("fetch", "-q", "--no-tags", "upstream", "main"));
  let target = git("rev-parse", "upstream/main");
  if (tag) {
    try {
      retry(`fetch ${tag}`, () => git("fetch", "-q", "--no-tags", "upstream", `refs/tags/${tag}`));
    } catch {
      die(`cannot fetch upstream tag ${tag}`);
    }
    target = git("rev-parse", "FETCH_HEAD^{commit}");
  }

  // The review range starts where the previous upstream merge left off, also
  // when this run follows a conflict merge committed by hand.
  let prev = git("merge-base", "HEAD", target);
  if (prev === target && mergedFrom(lastMerge(), target)) prev = git("merge-base", `${lastMerge()}^1`, target);

  if (gitOk("merge-base", "--is-ancestor", target, "HEAD")) {
    console.log(`main already contains upstream ${short(target)}.`);
  } else if (!spawn(["git", "merge", "-q", "--no-ff", "--no-commit", target]).ok) {
    review(prev, target, "HEAD");
    console.log(`Settle each CONFLICT above with one of its commands. For hooks/hooks.json also
port any hook contract change from upstream's hooks/session-start.sh into
hooks/devin-session-start.sh. Then run git commit --no-edit and rerun.`);
    process.exit(1);
  }

  const ver = version(target);
  stampDevinVersion();
  if (merging()) git("commit", "-q", "-m", `Merge upstream pstack-claude v${ver} (${short(target)})`);
  else if (!gitOk("diff", "--cached", "--quiet")) git("commit", "-q", "-m", `Devin: stamp plugin version ${ver}`);

  // Each fork upstream touched in this range, with its why and the commands for
  // keeping it, taking upstream's, or merging both. "Yours" is main as it stood
  // before the merge of target.
  const last = lastMerge();
  console.log();
  review(prev, target, mergedFrom(last, target) ? `${last}^1` : "HEAD");
  console.log();
  if (!check()) die("check.sh failed; fix the fork or tools/devin/forks.json in a new commit, then rerun");

  console.log(`\nupstream v${version(prev)} -> v${ver}, ${git("rev-list", "--count", `${prev}..${target}`)} commits`);
  spawn(["git", "--no-pager", "diff", "--stat", prev, target, "--", ...REVIEW_PATHS.map((p) => `${P}/${p}`)]);
  console.log("Review the paths above (sync-upstream skill, step 3). Nothing was pushed.");
}

// ---- install: update pstack from this fork in every local harness

// Prints a step, and runs it unless this is a dry run.
function step(ctx, argv, opts) {
  console.log(`  + ${[basename(argv[0]).replace(/\.(exe|cmd|bat)$/i, ""), ...argv.slice(1)].join(" ")}`);
  if (!ctx.dry && !spawn(argv, opts).ok) throw new Error(`${basename(argv[0])} ${argv.slice(1, 4).join(" ")} failed`);
}

const show = (r, pick) => {
  const lines = `${r.out}\n${r.err}`.split("\n");
  for (const l of pick(lines)) console.log(`  ${l}`);
};

function sameTree(a, b) {
  const files = (d) => {
    try {
      return readdirSync(d, { recursive: true }).filter((f) => statSync(join(d, f)).isFile()).sort();
    } catch {
      return null;
    }
  };
  const fa = files(a);
  const fb = files(b);
  return !!fa && !!fb && fa.join("\n") === fb.join("\n") && fa.every((f) => readFileSync(join(a, f)).equals(readFileSync(join(b, f))));
}

function moveAside(dir, label) {
  const to = join(mkdtempSync(join(tmpdir(), `${label}-`)), basename(dir));
  try {
    renameSync(dir, to);
  } catch (e) {
    if (e.code !== "EXDEV") throw e;
    cpSync(dir, to, { recursive: true });
    rmSync(dir, { recursive: true, force: true });
  }
}

function claude(bin, ctx) {
  const id = `pstack@${MARKET}`;
  const m = [].concat(JSON.parse(out([bin, "plugin", "marketplace", "list", "--json"]) || "[]")).find((m) => m.name === MARKET);
  const src = m ? m.repo || m.url || m.path || "" : "";
  if (src !== ctx.repo) {
    if (src) step(ctx, [bin, "plugin", "marketplace", "remove", MARKET]);
    step(ctx, [bin, "plugin", "marketplace", "add", ctx.repo]);
    step(ctx, [bin, "plugin", "install", id]);
  } else {
    step(ctx, [bin, "plugin", "marketplace", "update", MARKET]);
    step(ctx, [bin, "plugin", "update", id]);
    // The plugin cache is keyed by version, so a fork commit that keeps
    // upstream's version needs a reinstall to land.
    if (!ctx.dry) {
      const plugins = env.CLAUDE_CODE_PLUGIN_CACHE_DIR || join(env.CLAUDE_CONFIG_DIR || join(HOME, ".claude"), "plugins");
      const head = out(["git", "-C", m.installLocation || join(plugins, "marketplaces", MARKET), "rev-parse", "HEAD"]);
      const j = readJson(join(plugins, "installed_plugins.json"));
      const entries = (j.plugins ?? j)[id] ?? [];
      const have = (entries.find((x) => x.scope === "user") ?? entries[0] ?? {}).gitCommitSha ?? "";
      if (head !== have) {
        step(ctx, [bin, "plugin", "uninstall", id]);
        step(ctx, [bin, "plugin", "install", id]);
      }
    }
  }
  if (!ctx.dry)
    show(spawn([bin, "plugin", "list"], { quiet: true }), (lines) => {
      const i = lines.findIndex((l) => l.includes(id));
      return i < 0 ? [] : lines.slice(i + 1, i + 2).filter((l) => /Version:/.test(l)).map((l) => l.replace(/^\s*Version:\s*/, "version "));
    });
}

function codex(bin, ctx) {
  const id = `pstack@${MARKET}`;
  const row = out([bin, "plugin", "marketplace", "list"]).split("\n").map((l) => l.trim().split(/\s{2,}/)).find((r) => r[0] === MARKET);
  const root = row?.[1] ?? "";
  const src = root ? slug(out(["git", "-C", root, "remote", "get-url", "origin"])) : "";
  if (src !== ctx.repo) {
    if (root) step(ctx, [bin, "plugin", "marketplace", "remove", MARKET]);
    step(ctx, [bin, "plugin", "marketplace", "add", ctx.repo]);
    step(ctx, [bin, "plugin", "add", id]);
  } else {
    step(ctx, [bin, "plugin", "marketplace", "upgrade", MARKET]);
    // Codex runs a version-keyed copy of the plugin; refresh it when the
    // marketplace moved without a version bump.
    if (!ctx.dry) {
      const plugin = join(root, P);
      const v = readJson(join(plugin, ".codex-plugin", "plugin.json")).version;
      if (!sameTree(plugin, join(env.CODEX_HOME || join(HOME, ".codex"), "plugins", "cache", MARKET, "pstack", v))) {
        step(ctx, [bin, "plugin", "remove", id]);
        step(ctx, [bin, "plugin", "add", id]);
      }
    }
  }
  if (!ctx.dry) show(spawn([bin, "plugin", "list"], { quiet: true }), (lines) => lines.filter((l) => l.includes(id)));
}

// OpenCode 2.2.5's plugin list/update/remove do not see entries that its
// server loads, so the switch edits the one spec string in opencode.json and
// the update falls back to moving the git package cache aside, which the
// server refills from #main on reload.
function opencode(bin, ctx) {
  const spec = `github:${ctx.repo}#main`;
  const old = `github:${UPSTREAM}#main`;
  const conf = join(env.XDG_CONFIG_HOME || join(HOME, ".config"), "opencode", "opencode.json");
  const text = existsSync(conf) ? readFileSync(conf, "utf8") : "";
  if (text.includes(JSON.stringify(old))) {
    console.log(`  + replace ${old} with ${spec} in ${conf}`);
    if (!ctx.dry) writeFileSync(conf, text.replace(JSON.stringify(old), JSON.stringify(spec)));
  } else if (!text.includes(JSON.stringify(spec))) {
    step(ctx, [bin, "plugin", "add", spec]);
  }
  const cache = join(env.XDG_CACHE_HOME || join(HOME, ".cache"), "opencode", "npm");
  const ours = () => ls(cache).filter((d) => d.startsWith(`git-${basename(ctx.repo)}-`));
  if (ctx.dry || !spawn([bin, "plugin", "update", spec], { quiet: true }).ok) {
    for (const d of ours()) {
      console.log(`  + move ${join(cache, d)} aside to refetch ${spec}`);
      if (!ctx.dry) moveAside(join(cache, d), "opencode-pstack-cache");
    }
    step(ctx, [bin, "reload"]);
  }
  if (ctx.dry) return;
  // The server installs the package in the background after a reload.
  for (let n = 0; n < 40; n++) {
    const pkg = ours()
      .flatMap((d) => ls(join(cache, d)).map((s) => join(cache, d, s, "node_modules", "pstack")))
      .filter((p) => existsSync(p))
      .at(-1);
    const count = new Set(out([bin, "api", "get", "/api/skill"]).match(/"pstack-[a-z-]*"/g) ?? []).size;
    if (pkg && count) return console.log(`  version ${readJson(join(pkg, "package.json")).version}, ${count} pstack skills loaded`);
    Bun.sleepSync(3000);
  }
  throw new Error(`OpenCode did not fetch ${spec}; restart it and rerun`);
}

// Upstream's installer recipe stages a copy without agents/ and installs it.
// The fork then applies its Antigravity layer to that staged copy and installs
// it again (DEVIN.md, Antigravity layer).
function agy(bin, ctx) {
  const staged = join(env.XDG_DATA_HOME || join(HOME, ".local", "share"), "open-pstack", "pstack-agy");
  const installer = [BUN, "installer/bin/open-pstack.mjs", "--only", "agy"];
  if (ctx.dry) {
    show(spawn([...installer, "--dry-run"], { quiet: true, stdin: "ignore" }), (lines) => {
      const i = lines.findIndex((l) => l.startsWith("agy"));
      return i < 0 ? [] : lines.slice(i).filter((l) => l.trim());
    });
  } else if (!spawn([...installer, "--yes"], { quiet: true, stdin: "ignore" }).ok) {
    throw new Error("open-pstack --only agy failed");
  }
  step(ctx, [BUN, "tools/devin/agy-overlay.mjs", staged]);
  step(ctx, [bin, "plugin", "install", staged]);
  if (!ctx.dry)
    show(spawn([bin, "plugin", "list"], { quiet: true }), (lines) => {
      const i = lines.findIndex((l) => l.startsWith("- pstack"));
      return i < 0 ? [] : lines.slice(i, i + 3);
    });
}

function devin(D, ctx) {
  const e = { env: devinEnv(D) };
  const src = /^\s*source:\s*(.*)$/m.exec(spawn([D, "plugins", "info", "pstack"], { ...e, quiet: true }).out)?.[1].trim() ?? "";
  const plugin = resolve(P);
  if (src === plugin) console.log("  linked to this checkout; main is already live");
  else if (!src) step(ctx, [D, "plugins", "install", "--local", "-y", plugin], e);
  else step(ctx, [D, "plugins", "update", "pstack"], e);
}

const HARNESSES = {
  claude: { bin: () => Bun.which("claude"), update: claude },
  codex: { bin: () => Bun.which("codex"), update: codex },
  opencode: { bin: () => Bun.which("opencode"), update: opencode },
  agy: { bin: () => Bun.which("agy"), update: agy },
  devin: { bin: devinBin, update: devin },
};

function install(ids, dry) {
  const ctx = { dry, repo: slug(git("remote", "get-url", "origin")) };
  let fails = 0;
  for (const id of ids) {
    const bin = HARNESSES[id].bin();
    if (!bin) {
      console.log(`== ${id}: not found, skipped`);
      continue;
    }
    console.log(`== ${id}`);
    try {
      if (dry) HARNESSES[id].update(bin, ctx);
      else retry(id, () => HARNESSES[id].update(bin, ctx));
    } catch (e) {
      console.log(`FAIL ${id}: ${e.message}`);
      fails++;
    }
  }
  if (fails) console.log(`${fails} harness(es) failed`);
  return fails === 0;
}

// ---- all: the weekly refresh

function latestTag() {
  if (Bun.which("gh")) {
    const t = out(["gh", "release", "list", "-R", UPSTREAM, "-L", "1", "--exclude-pre-releases", "--json", "tagName", "-q", ".[0].tagName"]);
    if (t) return t;
  }
  const tags = retry("list upstream tags", () => git("ls-remote", "--refs", "--tags", `https://github.com/${UPSTREAM}.git`, "v*"))
    .split("\n")
    .map((l) => l.replace(/.*refs\/tags\//, ""))
    .filter((t) => /^v\d+\.\d+\.\d+$/.test(t));
  if (!tags.length) die("cannot find upstream's latest release; pass the tag");
  return tags.sort((a, b) => Bun.semver.order(a.slice(1), b.slice(1))).at(-1);
}

function all(tag, yes) {
  tag ??= latestTag();
  console.log(`== sync upstream ${tag}`);
  sync(tag);

  retry("fetch origin", () => git("fetch", "-q", "origin", "main"));
  const ahead = Number(git("rev-list", "--count", "origin/main..HEAD"));
  const behind = Number(git("rev-list", "--count", "HEAD..origin/main"));
  if (behind) die(`origin/main has ${behind} commit(s) main lacks; merge them first`);
  if (ahead) {
    console.log("\n== full check");
    if (!check("--full")) die("check.sh --full failed; fix it in a new commit and rerun");
    console.log();
    spawn(["git", "--no-pager", "log", "--oneline", "origin/main..HEAD"]);
    if (!yes) {
      if (!process.stdin.isTTY) die(`push ${ahead} commit(s) to origin/main: rerun with -y, or push by hand and rerun`, 2);
      if (!/^y/i.test(prompt(`Push these ${ahead} commit(s) to origin/main? [y/N]`) ?? "")) die("not pushed; rerun when ready", 2);
    }
    retry("push", () => {
      if (!spawn(["git", "push", "origin", "main"]).ok) throw new Error("git push failed");
    });
  } else {
    console.log("origin/main is up to date with main; nothing to push.");
  }

  console.log("\n== local installs");
  if (!install(Object.keys(HARNESSES), false)) die("the harness(es) above failed; rerun to retry them");
  if (!devinBin()) return;
  console.log("\n== end-to-end check");
  if (!check("--e2e")) process.exit(1);
}

const args = process.argv.slice(2);
if (args.includes("-h") || args.includes("--help")) {
  console.log(USAGE);
  process.exit(0);
}
const mode = args[0] === "sync" || args[0] === "install" ? args.shift() : "all";
const flags = args.filter((a) => a.startsWith("-"));
const pos = args.filter((a) => !a.startsWith("-"));
const bad = flags.find((f) => !{ all: ["-y"], sync: [], install: ["-n"] }[mode].includes(f));
if (bad) die(`unknown option ${bad}\n${USAGE}`);
if (mode !== "install" && pos.length > 1) die(USAGE);

try {
  process.chdir(git("rev-parse", "--show-toplevel"));
  if (mode === "sync") sync(pos[0]);
  else if (mode === "all") all(pos[0], flags.includes("-y"));
  else {
    const unknown = pos.filter((p) => !HARNESSES[p]);
    if (unknown.length) die(`unknown harness ${unknown.join(", ")}; known: ${Object.keys(HARNESSES).join(" ")}`);
    if (!install(pos.length ? pos : Object.keys(HARNESSES), flags.includes("-n"))) process.exit(1);
  }
} catch (e) {
  die(e.message);
}
