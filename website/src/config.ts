// Facts the whole site shares. Prices match Seddly/Resources/Seddly.storekit
// and the Play Console products; change them together.
export const SITE = 'https://seddly.com';
export const COMPANY = 'Pearson Media LLC';

export const EMAIL = {
  support: 'support@seddly.com',
  privacy: 'privacy@seddly.com',
  legal: 'legal@seddly.com',
};

/**
 * Store listings come from the build environment, so a page can never show a
 * badge for a listing that does not exist. Both are empty until launch.
 */
const appStoreId = process.env.APP_STORE_ID?.trim() ?? '';
if (appStoreId && !/^\d{6,12}$/.test(appStoreId)) {
  throw new Error(`APP_STORE_ID must be the numeric Apple ID of the app, got "${appStoreId}"`);
}

export const STORES = {
  appStoreId,
  ios: appStoreId ? `https://apps.apple.com/app/id${appStoreId}` : null,
  android:
    process.env.PLAY_STORE_LIVE === 'true'
      ? 'https://play.google.com/store/apps/details?id=com.pearsonmedia.seddly'
      : null,
};

export const RELEASED = Boolean(STORES.ios || STORES.android);

const query = (fields: Record<string, string>) =>
  Object.entries(fields)
    .map(([key, value]) => `${key}=${encodeURIComponent(value)}`)
    .join('&');

export const LAUNCH_MAILTO = `mailto:${EMAIL.support}?${query({
  subject: 'Tell me when Seddly launches',
  body: 'Please email me once when Seddly is available.\n\nMy phone is an iPhone / Android (delete one).',
})}`;

export const DELETE_MAILTO = `mailto:${EMAIL.privacy}?${query({
  subject: 'Delete my Seddly account',
  body: 'Please delete my Seddly account and its data.\n\nI signed in with: Apple / Google (delete one)\nEmail address on the account:',
})}`;

export const PRICES = {
  pro: { month: '$4.99', year: '$39.99', yearPerMonth: '$3.33' },
  proPlus: { month: '$9.99', year: '$79.99', yearPerMonth: '$6.67' },
};
