/**
 * Checks the built site: every internal link and asset exists, every anchor has
 * a target, every page has one h1, a description and a canonical address, and
 * the sitemap lists exactly the pages that can be indexed.
 */
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const dist = fileURLToPath(new URL('../dist/', import.meta.url));
const site = 'https://seddly.com';
const problems = [];

const files = readdirSync(dist, { recursive: true }).map(String);
const pages = files.filter((file) => file.endsWith('.html'));
const html = new Map(pages.map((file) => [file, readFileSync(join(dist, file), 'utf8')]));
if (pages.length === 0) problems.push('dist has no pages');

const redirects = readFileSync(join(dist, '_redirects'), 'utf8')
  .split('\n')
  .filter((line) => line.startsWith('/'))
  .map((line) => line.split(/\s+/)[0].replace(/\*$/, ''));

/** The file served for a path, or undefined. */
function resolve(path) {
  const direct = join(dist, decodeURIComponent(path));
  if (existsSync(direct) && statSync(direct).isFile()) return relative(dist, direct);
  const index = join(direct, 'index.html');
  // Pages end with a slash; without one the visitor gets a redirect first.
  if (path.endsWith('/') && existsSync(index)) return relative(dist, index);
  return undefined;
}

for (const [file, text] of html) {
  for (const [, name, value] of text.matchAll(/\s(href|src|content)="([^"]*)"/g)) {
    // content="#…" is a color.
    if (name === 'content' && value.startsWith('#')) continue;
    let url = value.replaceAll('&amp;', '&');
    if (url.startsWith(site)) url = url.slice(site.length) || '/';
    if (!url.startsWith('/') && !url.startsWith('#')) continue;
    const [path, hash] = url.split('#');
    const target = path === '' ? file : resolve(path.split('?')[0]);
    if (!target) {
      if (!redirects.some((prefix) => path.startsWith(prefix))) problems.push(`${file}: broken link ${value}`);
    } else if (hash && !html.get(target)?.includes(`id="${hash}"`)) {
      problems.push(`${file}: no element with id "${hash}" for ${value}`);
    }
  }

  const headings = text.match(/<h1[\s>]/g)?.length ?? 0;
  if (headings !== 1) problems.push(`${file}: ${headings} h1 elements`);
  if (!/<title>[^<]+<\/title>/.test(text)) problems.push(`${file}: no title`);
  if (!/<meta name="description" content="[^"]{40,}"/.test(text)) problems.push(`${file}: no useful description`);
}

const indexable = [...html].filter(([, text]) => !text.includes('noindex'));
const canonicals = indexable.map(([file, text]) => {
  const canonical = text.match(/rel="canonical" href="([^"]+)"/)?.[1];
  const expected = `${site}/${file.replace(/index\.html$/, '')}`;
  if (canonical !== expected) problems.push(`${file}: canonical is ${canonical}, expected ${expected}`);
  return expected;
});
const sitemap = [...readFileSync(join(dist, 'sitemap-0.xml'), 'utf8').matchAll(/<loc>([^<]+)/g)].map((match) => match[1]);
for (const url of canonicals) if (!sitemap.includes(url)) problems.push(`sitemap is missing ${url}`);
for (const url of sitemap) if (!canonicals.includes(url)) problems.push(`sitemap lists ${url}, which is not an indexable page`);

if (problems.length > 0) {
  console.error(problems.join('\n'));
  process.exit(1);
}
console.log(`${pages.length} pages checked, no broken links`);
