// Writes the files that depend on real ids or on the build date. App-link
// association files are left out when their ids are not configured: a
// placeholder would be cached by Apple and Google and would verify nothing.
import { mkdir, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const IOS_BUNDLE = 'com.pearsonmedia.Seddly';
const ANDROID_PACKAGE = 'com.pearsonmedia.seddly';

export function appleAssociation(teamId) {
  if (!teamId) return null;
  if (!/^[A-Z0-9]{10}$/.test(teamId)) {
    throw new Error(`APPLE_TEAM_ID must be 10 letters and digits, got "${teamId}"`);
  }
  return {
    applinks: {
      details: [{ appIDs: [`${teamId}.${IOS_BUNDLE}`], components: [{ '/': '/c/*' }] }],
    },
  };
}

export function assetLinks(fingerprints) {
  const list = (fingerprints ?? '').split(',').map((f) => f.trim().toUpperCase()).filter(Boolean);
  if (list.length === 0) return null;
  for (const f of list) {
    if (!/^([0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(f)) {
      throw new Error(`ANDROID_CERT_SHA256 must be colon-separated SHA-256 fingerprints, got "${f}"`);
    }
  }
  return [
    {
      relation: ['delegate_permission/common.handle_all_urls'],
      target: {
        namespace: 'android_app',
        package_name: ANDROID_PACKAGE,
        sha256_cert_fingerprints: list,
      },
    },
  ];
}

export function securityTxt(now = new Date()) {
  const expires = new Date(now);
  expires.setUTCMonth(expires.getUTCMonth() + 11);
  return [
    'Contact: https://github.com/dj-pearson/Seddly/security/advisories/new',
    'Contact: mailto:support@seddly.com',
    `Expires: ${expires.toISOString().slice(0, 10)}T00:00:00Z`,
    'Preferred-Languages: en',
    'Canonical: https://seddly.com/.well-known/security.txt',
    'Policy: https://github.com/dj-pearson/Seddly/blob/main/SECURITY.md',
    '',
  ].join('\n');
}

export default function platformFiles() {
  return {
    name: 'seddly-platform-files',
    hooks: {
      'astro:build:done': async ({ dir, logger }) => {
        const out = new URL('.well-known/', dir);
        await mkdir(fileURLToPath(out), { recursive: true });
        const write = (name, body) => writeFile(new URL(name, out), body);

        await write('security.txt', securityTxt());

        const apple = appleAssociation(process.env.APPLE_TEAM_ID?.trim());
        if (apple) await write('apple-app-site-association', JSON.stringify(apple, null, 2));
        else logger.warn('APPLE_TEAM_ID is not set: apple-app-site-association left out');

        const android = assetLinks(process.env.ANDROID_CERT_SHA256);
        if (android) await write('assetlinks.json', JSON.stringify(android, null, 2));
        else logger.warn('ANDROID_CERT_SHA256 is not set: assetlinks.json left out');
      },
    },
  };
}
