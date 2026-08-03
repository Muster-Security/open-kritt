import { prisma } from '../db.js';

// Post-scripts that ship with every open-kritt install (mirrors
// ensureDefaultWorkflows). Installed idempotently on boot. Create-if-missing:
// we never clobber a post-script an operator has since edited.

// The patch-suggester runs as an agent inside the checked-out repo workspace, so
// it can read the real file and produce a diff that actually applies. Its output
// is lifted into each finding's first-class `suggested_fix` field (see
// serialize.js) for "propose a fix as a PR" flows.
export const DEFAULT_POST_SCRIPTS = [
  {
    name: 'patch-suggester',
    description: 'Drafts a minimal remediation and a git-apply-able unified-diff patch for the affected file.',
    content: [
      'You are fixing the finding "{{summary}}" — a {{vulnerability_type}} at {{file_path}}:{{line}}.',
      '',
      'Context:',
      '- What it is: {{explanation}}',
      '- How it triggers: {{trigger_flow}}',
      '',
      'Open {{file_path}} in the repository, understand the surrounding code, and craft the SMALLEST safe',
      'change that closes the vulnerability without altering unrelated behaviour. Preserve the existing',
      'code style, indentation, and imports.',
      '',
      'Output two things:',
      '1. remediation: a short plain-language note on what to change and why.',
      '2. patch_diff: a single unified diff that `git apply` accepts, with real context lines. Use headers',
      '   rooted at repo-relative paths exactly like `--- a/{{file_path}}` and `+++ b/{{file_path}}`, and',
      '   correct `@@` hunk ranges. Do NOT wrap it in markdown fences. If you cannot produce a safe,',
      '   confident fix, return an empty patch_diff and explain why in remediation.',
      '',
      'Also set confidence to one of: high, medium, low.',
    ].join('\n'),
    outputFormat: { remediation: 'string', patch_diff: 'string', confidence: 'string' },
  },
];

export const DEFAULT_POST_SCRIPT_NAMES = DEFAULT_POST_SCRIPTS.map((ps) => ps.name);

export function isDefaultPostScriptName(name) {
  return DEFAULT_POST_SCRIPT_NAMES.includes(name);
}

export async function ensureDefaultPostScripts(client = prisma) {
  return client.$transaction(async (tx) => {
    await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext('open-kritt-default-post-scripts'))`;

    const installed = [];
    for (const ps of DEFAULT_POST_SCRIPTS) {
      const existing = await tx.postScript.findFirst({
        where: { name: ps.name },
        orderBy: { insertedAt: 'asc' },
        select: { id: true },
      });
      if (existing) continue; // never clobber an operator-edited default
      const saved = await tx.postScript.create({
        data: {
          name: ps.name,
          description: ps.description,
          content: ps.content,
          outputFormat: JSON.stringify(ps.outputFormat),
        },
      });
      installed.push(saved.name);
    }
    return installed;
  });
}
