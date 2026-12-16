#!/usr/bin/env node
// Claude Code PreToolUse hook. Claude only loads the CLAUDE.md files for its own working directory,
// so the first time an agent reads or edits a file in a repo outside it, this hands the agent that
// repo's CLAUDE.md (or AGENTS.md) files. Edits are refused until the agent has seen them.

import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, isAbsolute, join, relative, resolve } from 'node:path';

const READ_TOOLS = new Set(['Read']);

const input = JSON.parse(readFileSync(0, 'utf8'));
const file = input.tool_input?.file_path ?? input.tool_input?.notebook_path;
const cwd = input.cwd ?? process.cwd();
if (!file) process.exit(0);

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

const stateDir = join(tmpdir(), 'claude-repo-claude-md');
const stateFile = join(stateDir, `${input.session_id}-${input.agent_id ?? 'main'}.json`);
const seen = new Set(existsSync(stateFile) ? JSON.parse(readFileSync(stateFile, 'utf8')) : []);
const unseen = instructions.filter((path) => !seen.has(key(path)));
if (unseen.length === 0) process.exit(0);

mkdirSync(stateDir, { recursive: true });
writeFileSync(stateFile, JSON.stringify([...seen, ...unseen.map(key)]));

const text = unseen
  .map((path) => `Instructions from ${path}. Follow them for all work in this repo:\n\n${readFileSync(path, 'utf8')}`)
  .join('\n\n---\n\n');

const output = READ_TOOLS.has(input.tool_name)
  ? { hookEventName: 'PreToolUse', additionalContext: text }
  : {
      hookEventName: 'PreToolUse',
      permissionDecision: 'deny',
      permissionDecisionReason: `${text}\n\nThis edit was not applied. Apply it again, following these instructions.`,
    };
process.stdout.write(JSON.stringify({ hookSpecificOutput: output }));
