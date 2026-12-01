#!/usr/bin/env bash
# Verify Pi's real loader retains explicitly triggered skills when hidden.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
if ! command -v pi >/dev/null || ! command -v node >/dev/null; then
  echo 'SKIP: Pi and Node are required for skill discovery'
  exit 0
fi
PI_ENTRY="$(python3 -c 'import os,shutil; print(os.path.realpath(shutil.which("pi")))')"
PI_PACKAGE="$(dirname "$(dirname "$(dirname "$PI_ENTRY")")")"
node --input-type=module - "$ROOT" "$PI_PACKAGE" <<'JS'
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { join } from 'node:path';
const [root, pi] = process.argv.slice(2);
const { loadSkillsFromDir, formatSkillsForPrompt } = await import(pathToFileURL(join(pi, 'dist/core/skills.js')));
const dir = join(root, '.agents/skills');
const { skills, diagnostics } = loadSkillsFromDir({ dir, source: 'project' });
assert.deepEqual(diagnostics, [], 'Pi must load skills without diagnostics');
const agents = readFileSync(join(root, 'AGENTS.md'), 'utf8');
const named = new Set(readdirSync(dir).filter(name => agents.includes('`' + name + '`') || agents.includes('`/' + name + '`')));
for (const match of agents.matchAll(/\b[Ll]oad `\/?([a-z][a-z0-9-]*)`/g)) named.add(match[1]);
for (const name of ['quiet', 'stow', 'updatefirstmate', 'firstmate-coding-guidelines']) named.add(name);
assert.ok(named.size > 0, 'expected explicitly named skills');
const prompt = formatSkillsForPrompt(skills, 'read');
let hidden = 0;
for (const name of named) {
  const skill = skills.find(item => item.name === name);
  assert.ok(skill, `Pi cannot resolve ${name}`);
  assert.equal(skill.filePath, join(dir, name, 'SKILL.md'));
  assert.ok(readFileSync(skill.filePath, 'utf8').includes('# '), `${name} has no readable instructions`);
  if (skill.disableModelInvocation) {
    hidden++;
    assert.ok(!prompt.includes(`<name>${name}</name>`), `${name} is advertised`);
  }
}
assert.ok(hidden > 0, 'expected hidden named skills');
for (const skill of skills.filter(item => !named.has(item.name))) {
  assert.equal(skill.disableModelInvocation, false, `${skill.name} lacks an explicit always-loaded trigger`);
}
console.log(`PASS: ${named.size} named skills resolve and load; ${hidden} stay out of Pi's prompt`);
JS
