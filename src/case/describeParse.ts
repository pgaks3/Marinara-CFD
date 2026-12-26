/** Parse failures in designer words; the raw message is kept as a suffix. */
const RULES: [RegExp, string][] = [
  [/not JSON/i, 'The parser ran but returned nothing usable \u2014 gmsh is probably missing from the engine.'],
  [/breech_face|cap_face/, 'The file needs a face named breech_face and one named cap_face. Rename them in CAD and re-export.'],
  [/could not read the STEP|no such file/i, 'The STEP file could not be opened. Check that it exports cleanly and try again.'],
  [/gmsh|python3/i, 'The geometry engine did not start. Run setup again, then retry.'],
];

export function explainParse(message: string): string {
  for (const [re, text] of RULES) if (re.test(message)) return `${text} (${message})`;
  return message;
}