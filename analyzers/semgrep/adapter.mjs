// Semgrep with the community rules baked into the image (no network at run time),
// split by category at build time: this container loads /rules/<MCR_CATEGORY>.
// A low-confidence rule never blocks.

import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { run, serve } from '../_kit/serve.mjs';

const RULES = process.env.SEMGREP_RULES ?? '/rules';

const version = (await run('semgrep', ['--version'])).stdout.trim();

const info = {
  name: 'semgrep',
  version,
  languages: ['typescript', 'javascript', 'python', 'go', 'java', 'kotlin', 'scala', 'csharp', 'ruby', 'php', 'rust', 'c', 'swift', 'dockerfile', 'yaml', 'bash'],
  extensions: ['.ts', '.tsx', '.js', '.jsx', '.mjs', '.cjs', '.py', '.go', '.java', '.kt', '.kts', '.scala', '.cs', '.rb', '.php', '.rs', '.c', '.h', '.swift', '.yml', '.yaml', '.properties', '.sh', 'Dockerfile'],
};

// C# 12 primary constructors (`class A(int x)`); Semgrep's parser can't read them yet (1.188).
const PRIMARY_CTOR = /\b(?:class|struct)\s+\w+\s*(?:<[^>]*>)?\s*\(/;

// Semgrep errors as notes. Parse errors in C# files with a primary constructor collapse into one line:
// Roslyn (dotnet) reads those files, so they are expected, not a problem to look at.
// The check is per file: one primary constructor hides every Semgrep syntax error in that file,
// real ones included. Acceptable, since Roslyn reports those as build errors.
export function notesOf(errors, readFile) {
  const skipped = new Set();
  const notes = [];
  for (const e of errors) {
    const text = `${e.path ?? ''} ${e.message ?? e.type ?? ''}`.trim();
    if (e.path?.endsWith('.cs') && /syntax error/i.test(e.message ?? '') && PRIMARY_CTOR.test(readFile(e.path) ?? '')) skipped.add(e.path);
    else notes.push(text);
  }
  if (skipped.size) {
    const files = [...skipped];
    const list = files.slice(0, 5).join(', ') + (files.length > 5 ? ` and ${files.length - 5} more` : '');
    notes.unshift(`semgrep can't parse C# primary constructors, so it skipped ${files.length} file(s); Roslyn covers them: ${list}`);
  }
  return notes.slice(0, 20);
}

export function severityOf(semgrepSeverity, metadata = {}) {
  const base = { ERROR: 'high', WARNING: 'medium', INFO: 'low' }[semgrepSeverity] ?? 'medium';
  return base === 'high' && String(metadata.confidence ?? '').toUpperCase() === 'LOW' ? 'medium' : base;
}

async function analyze({ root, files, category }) {
  const rules = join(RULES, category);
  if (!existsSync(rules)) return { findings: [], notes: [`no semgrep rules for ${category}`] };
  if (files.length === 0) return { findings: [], notes: [] };
  const result = await run(
    'semgrep',
    ['scan', '--config', rules, '--json', '--metrics=off', '--disable-version-check', '--quiet', '--', ...files],
    { cwd: root, env: { ...process.env, HOME: '/tmp' } },
  );
  // Semgrep exits 1 when it has findings; anything without parseable JSON is a failure.
  let parsed;
  try {
    parsed = JSON.parse(result.stdout);
  } catch {
    throw new Error(`semgrep failed (exit ${result.code}): ${result.stderr.slice(0, 500)}`);
  }
  const findings = (parsed.results ?? []).map((r) => {
    const metadata = r.extra?.metadata ?? {};
    return {
      // The id carries the rules folder (rules.<category>.); drop it so the id does not depend on the split.
      ruleId: r.check_id.replace(/^rules\.(?:security|correctness|reliability|best-practices)\./, ''),
      message: String(r.extra?.message ?? r.check_id).trim(),
      file: r.path,
      line: r.start?.line ?? 1,
      endLine: r.end?.line,
      column: r.start?.col,
      category,
      severity: severityOf(r.extra?.severity, metadata),
      helpUri: metadata.source ?? (Array.isArray(metadata.references) ? metadata.references[0] : undefined),
    };
  });
  const notes = notesOf(parsed.errors ?? [], (path) => {
    try { return readFileSync(join(root, path), 'utf8'); } catch { return undefined; }
  });
  return { findings, notes };
}

if (process.env.MCR_ROOT) serve({ info, analyze });
