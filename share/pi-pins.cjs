#!/usr/bin/env node
// Audit and bump the nix-pinned npm tree for pi extensions.
//
// The writable manifest is programs.pi.pins.manifestRoot (default
// programs.pi.npm.npmRoot); pi.nix builds the node_modules from npmRoot with
// importNpmLock, and `pi-pins bump` is the only thing that should edit it.
// The nix wrapper supplies PI_PINS_MANIFEST, PI_PINS_REPO, PI_PINS_ATTR and
// PI_PINS_SEMVER (npm's own semver, so range checks match npm resolution).
'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

if (!process.env.PI_PINS_SEMVER) {
  console.error('pi-pins: PI_PINS_SEMVER is not set (run it via the nix wrapper)');
  process.exit(2);
}
const semver = require(process.env.PI_PINS_SEMVER);

const MANIFEST = process.env.PI_PINS_MANIFEST;
const REPO = process.env.PI_PINS_REPO || '';
const ATTR = process.env.PI_PINS_ATTR || '';
const OSV = 'https://api.osv.dev';
const STATE_FILE = path.join(
  process.env.XDG_STATE_HOME || path.join(os.homedir(), '.local', 'state'),
  'pi-pins',
  'seen.json',
);

const readJson = (file) => JSON.parse(fs.readFileSync(file, 'utf8'));

const packageName = (nodePath) => nodePath.slice(nodePath.lastIndexOf('node_modules/') + 'node_modules/'.length);

function resolveDep(lock, base, dep) {
  let cur = base;
  for (;;) {
    const candidate = cur ? `${cur}/node_modules/${dep}` : `node_modules/${dep}`;
    if (lock.packages[candidate]) return candidate;
    if (cur.includes('/node_modules/')) cur = cur.slice(0, cur.lastIndexOf('/node_modules/'));
    else if (cur.startsWith('node_modules/')) cur = '';
    else return null;
  }
}

// Parents whose dependency declaration resolved to this exact node_modules path.
function parentsOf(lock, nodePath) {
  const parents = [];
  for (const base of Object.keys(lock.packages)) {
    const pkg = lock.packages[base];
    for (const field of ['dependencies', 'optionalDependencies']) {
      for (const [dep, range] of Object.entries(pkg[field] || {})) {
        if (resolveDep(lock, base, dep) === nodePath) {
          parents.push({ parent: base, dep, range });
        }
      }
    }
  }
  return parents;
}

async function fetchJson(url, options) {
  const res = await fetch(url, { ...options, signal: AbortSignal.timeout(45000) });
  if (!res.ok) throw new Error(`${options?.method || 'GET'} ${url}: HTTP ${res.status}`);
  return res.json();
}

// OSV range events pair up introduced/fixed; a version inside a pair is affected.
// One advisory can list several `affected` entries for the same package (one
// per version range), so scan all of them.
function summarizeAdvisory(doc, name, installed) {
  const affectedEntries = (doc.affected || []).filter(
    (a) => a.package?.ecosystem === 'npm' && a.package?.name === name,
  );
  if (!affectedEntries.length) return null;

  let affectedHere = false;
  const fixes = [];
  for (const affected of affectedEntries) {
    if (Array.isArray(affected.versions) && affected.versions.includes(installed)) {
      affectedHere = true;
    }
    for (const range of affected.ranges || []) {
      // Events pair up an interval start with an end bound. A leading bound
      // (no `introduced`) means the interval starts at 0; a trailing start
      // means the interval is open-ended.
      let start = '0.0.0';
      for (const ev of range.events || []) {
        if ('introduced' in ev) {
          start = ev.introduced === '0' ? '0.0.0' : ev.introduced;
        }
        if ('fixed' in ev || 'last_affected' in ev || 'limit' in ev) {
          const bound = ev.fixed ?? ev.last_affected ?? ev.limit;
          const inclusive = 'last_affected' in ev;
          const inRange =
            start !== null &&
            semver.gte(installed, start) &&
            (inclusive ? semver.lte(installed, bound) : semver.lt(installed, bound));
          if (inRange) {
            affectedHere = true;
            if ('fixed' in ev) fixes.push(bound);
          }
          start = null;
        }
      }
      if (start !== null && semver.gte(installed, start)) affectedHere = true;
    }
  }
  if (!affectedHere) return null;

  return {
    id: doc.id,
    aliases: doc.aliases || [],
    summary: doc.summary || '',
    severity: doc.database_specific?.severity || 'UNKNOWN',
    fixed: fixes.length ? [...new Set(fixes)].sort(semver.compare)[0] : null,
  };
}

async function osvFindings(lock) {
  const nodes = Object.entries(lock.packages).filter(([nodePath]) => nodePath !== '');
  const uniqueKeys = [
    ...new Set(nodes.map(([nodePath, info]) => `${packageName(nodePath)}@${info.version}`)),
  ];
  const queries = uniqueKeys.map((key) => {
    const at = key.lastIndexOf('@');
    return { package: { ecosystem: 'npm', name: key.slice(0, at) }, version: key.slice(at + 1) };
  });

  const batch = await fetchJson(`${OSV}/v1/querybatch`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ queries }),
  });
  const idsByKey = new Map();
  const ids = new Set();
  batch.results.forEach((result, i) => {
    const list = (result.vulns || []).map((v) => v.id);
    idsByKey.set(uniqueKeys[i], list);
    list.forEach((id) => ids.add(id));
  });

  const advisories = new Map();
  await Promise.all(
    [...ids].map(async (id) => advisories.set(id, await fetchJson(`${OSV}/v1/vulns/${id}`))),
  );

  const analyses = [];
  for (const [nodePath, info] of nodes) {
    const name = packageName(nodePath);
    const hits = idsByKey.get(`${name}@${info.version}`) || [];
    if (!hits.length) continue;
    const vulns = hits
      .map((id) => summarizeAdvisory(advisories.get(id), name, info.version))
      .filter(Boolean);
    if (!vulns.length) continue;

    const parents = parentsOf(lock, nodePath);
    const isDirect = parents.some((p) => p.parent === '');
    const noFix = vulns.filter((v) => !v.fixed);
    const fixes = vulns.filter((v) => v.fixed);
    const required = fixes.reduce(
      (max, v) => (max === null || semver.gt(v.fixed, max) ? v.fixed : max),
      null,
    );

    let target = null;
    let blocked = null;
    if (required === null) {
      blocked = 'no fixed version published';
    } else if (isDirect) {
      target = required;
    } else {
      const ranges = parents.map((p) => p.range).filter(Boolean);
      if (ranges.length && ranges.every((r) => semver.satisfies(required, r))) {
        target = required;
      } else {
        const blockers = parents
          .map((p) => `${p.parent ? packageName(p.parent) : `${p.parent}`}@${lock.packages[p.parent]?.version ?? 'root'} wants ${p.range}`)
          .join(', ');
        blocked = `needs ${required}, but ${blockers}`;
      }
    }
    analyses.push({ nodePath, name, version: info.version, isDirect, vulns, noFix, required, target, blocked, parents });
  }
  return analyses;
}

async function collect(manifestDir) {
  const pkg = readJson(path.join(manifestDir, 'package.json'));
  const lock = readJson(path.join(manifestDir, 'package-lock.json'));
  const findings = await osvFindings(lock);
  return { pkg, lock, findings };
}

const severityRank = (s) => ['UNKNOWN', 'LOW', 'MODERATE', 'HIGH', 'CRITICAL'].indexOf(s);

function describeVulns(vulns) {
  return vulns
    .map(
      (v) =>
        `${v.id} (${String(v.severity).toLowerCase()}${v.fixed ? `, fixed ${v.fixed}` : ''}): ${v.summary}`,
    )
    .join('\n      ');
}

function printFindings(findings) {
  const fixable = findings.filter((f) => f.target);
  const blocked = findings.filter((f) => !f.target);
  if (!findings.length) {
    console.log('pi-pins: no known advisories for the pinned packages');
    return;
  }
  console.log(`pi-pins: ${findings.length} vulnerable package instance(s)`);
  if (fixable.length) {
    console.log('\nFixable with `pi-pins bump`:');
    for (const f of fixable) {
      console.log(`  ${f.name} ${f.version} -> >= ${f.target}${f.isDirect ? ' (direct pin)' : ''}`);
      console.log(`      ${describeVulns(f.vulns)}`);
      if (f.noFix.length) {
        console.log(`      (${f.noFix.length} advisory(ies) have no fixed version yet)`);
      }
    }
  }
  if (blocked.length) {
    console.log('\nBlocked upstream (no in-range fix):');
    for (const f of blocked) {
      console.log(`  ${f.name} ${f.version}${f.parents.length > 1 ? ` (${f.nodePath})` : ''} — ${f.blocked}`);
      console.log(`      ${describeVulns(f.vulns)}`);
    }
  }
}

function notify(findings) {
  let previous = [];
  try {
    const parsed = JSON.parse(fs.readFileSync(STATE_FILE, 'utf8'));
    if (Array.isArray(parsed)) previous = parsed;
  } catch {
    previous = [];
  }
  const previousSet = new Set(previous);
  const currentKeys = findings.flatMap((f) => f.vulns.map((v) => `${f.nodePath}|${v.id}`));
  const newFindings = findings
    .map((f) => ({ ...f, vulns: f.vulns.filter((v) => !previousSet.has(`${f.nodePath}|${v.id}`)) }))
    .filter((f) => f.vulns.length);

  if (!newFindings.length) {
    fs.mkdirSync(path.dirname(STATE_FILE), { recursive: true });
    fs.writeFileSync(STATE_FILE, JSON.stringify(currentKeys, null, 2) + '\n');
    console.log('pi-pins: no new advisories since the last run');
    return;
  }
  newFindings.sort((a, b) => Number(Boolean(b.target)) - Number(Boolean(a.target)));
  const severe = newFindings.some((f) => f.vulns.some((v) => severityRank(v.severity) >= severityRank('HIGH')));
  const lines = newFindings.slice(0, 6).map((f) => {
    const ids = f.vulns.map((v) => v.id).join(', ');
    return `${f.name} ${f.version} — ${f.target ? `bump fixes (>= ${f.target})` : 'blocked upstream'} (${ids})`;
  });
  if (newFindings.length > 6) lines.push(`… and ${newFindings.length - 6} more`);
  lines.push('Run `pi-pins audit` for details.');
  const title = `pi extension pins: ${newFindings.length} package(s) with new advisories`;
  const body = lines.join('\n');
  console.log(`${title}\n${body}`);

  const r = spawnSync('notify-send', ['--app-name=pi-pins', '-u', severe ? 'critical' : 'normal', title, body], {
    encoding: 'utf8',
  });
  if (r.error || r.status !== 0) {
    // Leave the state untouched so the next run retries the notification.
    console.error(`pi-pins: notify-send failed: ${r.error?.message || r.stderr?.trim() || `exit ${r.status}`}`);
    return;
  }
  fs.mkdirSync(path.dirname(STATE_FILE), { recursive: true });
  fs.writeFileSync(STATE_FILE, JSON.stringify(currentKeys, null, 2) + '\n');
}

function runNpm(cwd, cacheDir, args) {
  const env = {
    ...process.env,
    npm_config_cache: cacheDir,
    npm_config_update_notifier: 'false',
    npm_config_fund: 'false',
    npm_config_audit: 'false',
  };
  const r = spawnSync('npm', args, { cwd, env, encoding: 'utf8' });
  if (r.status !== 0) {
    process.stderr.write(r.stdout || '');
    process.stderr.write(r.stderr || '');
    throw new Error(`npm ${args.join(' ')} failed (exit ${r.status})`);
  }
  return r;
}

function diffLocks(before, after) {
  const direct = [];
  for (const [name, version] of Object.entries(after.packageJson.dependencies || {})) {
    if ((before.packageJson.dependencies || {})[name] !== version) {
      direct.push(`${name} ${before.packageJson.dependencies?.[name] ?? '(new)'} -> ${version}`);
    }
  }
  const transitive = [];
  const oldPackages = before.lock.packages;
  const newPackages = after.lock.packages;
  for (const key of new Set([...Object.keys(oldPackages), ...Object.keys(newPackages)])) {
    if (key === '') continue;
    const oldVersion = oldPackages[key]?.version;
    const newVersion = newPackages[key]?.version;
    if (oldVersion !== newVersion) {
      transitive.push(`${packageName(key)} ${oldVersion ?? '(added)'} -> ${newVersion ?? '(removed)'}`);
    }
  }
  return { direct, transitive };
}

async function bump({ all, build }) {
  const manifestDir = MANIFEST;
  const before = await collect(manifestDir);
  const beforeKeys = new Set(before.findings.flatMap((f) => f.vulns.map((v) => `${f.name}@${f.version}|${v.id}`)));

  const directSpecs = [];
  const transitiveNames = [];
  if (all) {
    for (const name of Object.keys(before.pkg.dependencies || {})) directSpecs.push(`${name}@latest`);
  } else {
    const actionable = before.findings.filter((f) => f.target);
    if (!actionable.length) {
      console.log('pi-pins: no security-driven updates available; use `--all` to bump every pin');
      return 0;
    }
    for (const f of actionable) {
      if (f.isDirect) {
        if (!directSpecs.includes(`${f.name}@latest`)) directSpecs.push(`${f.name}@latest`);
      } else if (!transitiveNames.includes(f.name)) {
        transitiveNames.push(f.name);
      }
    }
  }

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'pi-pins-'));
  try {
    const cacheDir = path.join(tmp, 'npm-cache');
    fs.copyFileSync(path.join(manifestDir, 'package.json'), path.join(tmp, 'package.json'));
    fs.copyFileSync(path.join(manifestDir, 'package-lock.json'), path.join(tmp, 'package-lock.json'));
    const common = ['--package-lock-only', '--legacy-peer-deps', '--no-audit', '--no-fund'];

    if (all) {
      // Direct pins only: a blanket `npm update` can re-dedupe shared transitive
      // deps onto older vulnerable versions (e.g. zod 4.6.7 back down to 3.25.76).
      runNpm(tmp, cacheDir, ['install', ...directSpecs, ...common, '--save-exact']);
    } else {
      if (directSpecs.length) runNpm(tmp, cacheDir, ['install', ...directSpecs, ...common, '--save-exact']);
      if (transitiveNames.length) runNpm(tmp, cacheDir, ['update', ...transitiveNames, ...common]);
    }

    const newPkg = readJson(path.join(tmp, 'package.json'));
    const newLock = readJson(path.join(tmp, 'package-lock.json'));
    const changes = diffLocks(
      { packageJson: before.pkg, lock: before.lock },
      { packageJson: newPkg, lock: newLock },
    );
    if (!changes.direct.length && !changes.transitive.length) {
      console.log('pi-pins: pins already up to date');
      return 0;
    }

    // Report against the new tree before touching the repo.
    const afterFindings = await osvFindings(newLock);
    const afterKeys = new Set(afterFindings.flatMap((f) => f.vulns.map((v) => `${f.name}@${f.version}|${v.id}`)));
    const cleared = [...beforeKeys].filter((k) => !afterKeys.has(k)).length;

    fs.copyFileSync(path.join(tmp, 'package.json'), path.join(manifestDir, 'package.json'));
    fs.copyFileSync(path.join(tmp, 'package-lock.json'), path.join(manifestDir, 'package-lock.json'));

    console.log(`pi-pins: updated ${manifestDir}`);
    if (changes.direct.length) {
      console.log('Direct pins:');
      for (const line of changes.direct) console.log(`  ${line}`);
    }
    if (changes.transitive.length) {
      console.log('Transitive deps:');
      for (const line of changes.transitive) console.log(`  ${line}`);
    }
    console.log(`Advisories cleared: ${cleared}`);
    const remaining = afterFindings;
    if (remaining.length) {
      printFindings(remaining);
    } else {
      console.log('pi-pins: no known advisories remain for the pinned packages');
    }

    if (build && REPO && ATTR) {
      const probe = spawnSync('nix', ['--version'], { encoding: 'utf8' });
      if (probe.error || probe.status !== 0) {
        console.error('pi-pins: nix not on PATH, skipping build verification (pass --no-build to silence)');
      } else {
        console.log(`pi-pins: verifying with nix build path:${REPO}#${ATTR}`);
        const r = spawnSync('nix', ['build', `path:${REPO}#${ATTR}`, '--no-link'], { stdio: 'inherit' });
        if (r.status !== 0) {
          console.error('pi-pins: build failed; the manifest was updated, inspect with git diff');
          return 1;
        }
        console.log('pi-pins: build ok');
      }
    } else if (build) {
      console.log('pi-pins: programs.pi.pins.repo is not set, skipping build verification');
    }
    console.log('pi-pins: review the diff, commit, then switch');
    return 0;
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

async function main() {
  const args = process.argv.slice(2);
  const cmd = args[0];
  if (cmd === 'audit') {
    const { findings } = await collect(MANIFEST);
    printFindings(findings);
    if (args.includes('--notify')) notify(findings);
    return 0;
  }
  if (cmd === 'bump') {
    return bump({
      all: args.includes('--all'),
      build: !args.includes('--no-build'),
    });
  }
  console.error('usage: pi-pins audit [--notify]\n       pi-pins bump [--all] [--no-build]');
  return 2;
}

main().then(
  (code) => process.exit(code),
  (err) => {
    console.error(`pi-pins: ${err.message}`);
    process.exit(1);
  },
);
