#!/usr/bin/env node
// Claude Code PreToolUse hook: gives an agent the CLAUDE.md files of repos outside its working directory.

import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, isAbsolute, join, relative, resolve } from 'node:path';

const MAX_INLINE_CHARS = 9000;

const input = JSON.parse(readFileSync(0, 'utf8'));
const file = input.tool_input?.file_path ?? input.tool_input?.notebook_path;
const cwd = input.cwd ?? process.cwd();
if (!file || !input.session_id) process.exit(0);

const key = (p) => (process.platform === 'win32' ? resolve(p).toLowerCase() : resolve(p));
const within = (child, parent) => {
  const rel = relative(key(parent), key(child));
  return rel === '' || (!rel.startsWith('..') && !isAbsolute(rel));
};

const target = resolve(cwd, file);
if (within(target, cwd)) process.exit(0);

const dirs = [];
for (let dir = dirname(target); !within(cwd, dir); dir = dirname(dir)) {
  dirs.unshift(dir);
  if (existsSync(join(dir, '.git'))) break;
  if (dirname(dir) === dir) process.exit(0);
}

const instructions = dirs
  .map((dir) => ['CLAUDE.md', 'AGENTS.md'].map((name) => join(dir, name)).find(existsSync))
  .filter(Boolean);

const stateFile = join(tmpdir(), 'claude-repo-claude-md', `${input.session_id}-${input.agent_id ?? 'main'}.json`);
const readSeen = () => {
  try {
    const paths = JSON.parse(readFileSync(stateFile, 'utf8'));
    return Array.isArray(paths) ? paths : [];
  } catch {
    return [];
  }
};
const seen = new Set(readSeen());
const unseen = instructions.filter((path) => !seen.has(key(path)));
if (unseen.length === 0) process.exit(0);

const inline = unseen
  .map((path) => `Instructions from ${path}. Follow them for all work in this repo:\n\n${readFileSync(path, 'utf8')}`)
  .join('\n\n---\n\n');
const text =
  inline.length <= MAX_INLINE_CHARS
    ? inline
    : `This repo has instructions you haven't seen. Read these files in full now and follow them for all work in it:\n${unseen.join('\n')}`;

let saved = true;
try {
  mkdirSync(dirname(stateFile), { recursive: true });
  writeFileSync(stateFile, JSON.stringify([...seen, ...unseen.map(key)]));
} catch {
  saved = false;
}

const output =
  input.tool_name === 'Read' || !saved
    ? { hookEventName: 'PreToolUse', additionalContext: text }
    : {
        hookEventName: 'PreToolUse',
        permissionDecision: 'deny',
        permissionDecisionReason: `${text}\n\nThis edit was not applied. Apply it again, following these instructions.`,
      };
process.stdout.write(JSON.stringify({ hookSpecificOutput: output }));
