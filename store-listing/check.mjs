// Checks store-listing/app-store.md against App Store Connect's limits.
// Run: node store-listing/check.mjs
import { readFileSync } from 'node:fs';

const text = readFileSync(new URL('./app-store.md', import.meta.url), 'utf8');

/** The fenced block under "## <heading>", or undefined. */
function field(heading) {
  const section = text.split(/^## /m).find((part) => part.startsWith(heading));
  return section?.match(/```text\n([\s\S]*?)\n```/)?.[1];
}

const limits = { Name: 30, Subtitle: 30, Keywords: 100, 'Promotional text': 170, Description: 4000, 'Review notes': 4000 };
const problems = [];
const values = {};
for (const [name, limit] of Object.entries(limits)) {
  const value = field(name);
  if (value === undefined) {
    problems.push(`${name}: no fenced text block`);
    continue;
  }
  values[name] = value;
  // App Store Connect counts characters, not bytes.
  const length = [...value].length;
  console.log(`${name}: ${length}/${limit}`);
  if (length > limit) problems.push(`${name} is ${length} characters, the limit is ${limit}`);
  if (length === 0) problems.push(`${name} is empty`);
}

const words = (s) => (s ?? '').toLowerCase().match(/[a-z0-9+]+/g) ?? [];
if (values.Keywords !== undefined) {
  const keywords = values.Keywords;
  if (/\s/.test(keywords)) problems.push('Keywords contain whitespace');
  const terms = keywords.split(',');
  if (terms.some((term) => term === '')) problems.push('Keywords have an empty entry');
  const seen = new Set();
  for (const term of terms.map((t) => t.toLowerCase())) {
    if (seen.has(term)) problems.push(`Keyword "${term}" is repeated`);
    seen.add(term);
  }
  // Apple indexes the name and subtitle already; repeating a word wastes room.
  // Singular and plural count as the same word.
  const stem = (w) => w.replace(/s$/, '');
  const taken = new Set([...words(values.Name), ...words(values.Subtitle)].map(stem));
  for (const word of words(keywords)) {
    if (taken.has(stem(word))) problems.push(`Keyword word "${word}" is already in the name or subtitle`);
  }
}

for (const url of ['https://seddly.com/support/', 'https://seddly.com/']) {
  if (!text.includes(`| ${url} |`)) problems.push(`URL table is missing ${url}`);
}

if (problems.length > 0) {
  console.error(problems.map((p) => `- ${p}`).join('\n'));
  process.exit(1);
}
console.log('Store listing OK');
