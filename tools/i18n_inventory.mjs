// Inventory of UI copy that is NOT available in all 12 Flotaryx languages.
// Usage: node tools/i18n_inventory.mjs [repoRoot] > docs/I18N_INVENTORY.md
// Read-only. Heuristic: it finds two-language helpers (pl/en) and files that
// hold user-facing literals outside the shared tr()/GarageUiText/... tables.
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';

const root = process.argv[2] || '.';
const lib = join(root, 'lib');
const walk = (d) => readdirSync(d).flatMap((n) => {
  const p = join(d, n);
  return statSync(p).isDirectory() ? walk(p) : p.endsWith('.dart') ? [p] : [];
});
const TABLE_FILES = /(localization|_text|_ui_text|material_localization)\.dart$/;
const rows = [];
for (const file of walk(lib)) {
  const rel = relative(root, file);
  if (TABLE_FILES.test(rel)) continue;
  const src = readFileSync(file, 'utf8');
  const twoLang = (src.match(/_copy\(\s*['"]|_t\(\s*['"][^'"]*['"]\s*,\s*['"]|language\.value\s*==\s*'pl'\s*\?/g) || []).length;
  const literals = (src.match(/\bText\(\s*(?:const\s+)?['"][A-Za-zÀ-ſ][^'"$]{3,}['"]/g) || []).length;
  const usesTables = /\btr\(|\btrf\(|GarageUiText\.|GarageBillingText\./.test(src);
  if (twoLang || literals) rows.push({ rel, twoLang, literals, usesTables });
}
rows.sort((a, b) => (b.twoLang * 3 + b.literals) - (a.twoLang * 3 + a.literals));
const sum = (k) => rows.reduce((s, r) => s + r[k], 0);
console.log('# Inwentaryzacja tekstów spoza tabel 12 języków\n');
console.log(`Pliki z tekstami poza wspólnymi tabelami: **${rows.length}**. Wywołania dwujęzyczne (pl/en): **${sum('twoLang')}**. Literały w \`Text(...)\`: **${sum('literals')}**.\n`);
console.log('Heurystyka, nie dowód. Każdy wiersz do ręcznego przeglądu.\n');
console.log('| Plik | pl/en helper | literały Text() | używa tabel tr/GarageUiText |\n|---|---:|---:|:--:|');
for (const r of rows) console.log(`| \`${r.rel}\` | ${r.twoLang} | ${r.literals} | ${r.usesTables ? 'tak' : 'nie'} |`);
