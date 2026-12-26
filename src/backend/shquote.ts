/**
 * POSIX single-quote a string for safe interpolation into a bash command.
 * Inside single quotes nothing is expanded, so only `'` needs escaping.
 */
export function shq(s: string): string {
  if (s === '') return "''";
  return "'" + s.replace(/'/g, `'\\''`) + "'";
}

/** Join an argv array into a single safe command string. */
export function shjoin(argv: string[]): string {
  if (argv.length === 0) throw new Error('empty argv');
  return argv.map(shq).join(' ');
}

/** Validate that a path is absolute in POSIX terms before quoting it. */
export function shqPath(p: string): string {
  if (!p.startsWith('/')) throw new Error(`expected absolute path, got: ${p}`);
  return shq(p);
}
