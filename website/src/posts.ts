export interface Post {
  slug: string;
  title: string;
  description: string;
  topic: string;
  published: string;
  updated: string;
}

export const posts: Post[] = [
  {
    slug: 'how-to-document-landlord-promises',
    title: 'How to document what your landlord promises',
    description: 'Four habits that turn a pile of screenshots into a record you can use when a repair does not happen.',
    topic: 'Renters',
    published: '2026-03-23',
    updated: '2026-12-22',
  },
  {
    slug: 'freelance-client-payment-tracking',
    title: 'How to keep track of what clients promise to pay',
    description: 'Payment dates, scope and approvals get agreed in chat. Here is what to keep and how to follow up.',
    topic: 'Freelancers',
    published: '2026-03-23',
    updated: '2026-12-22',
  },
  {
    slug: 'screenshots-as-evidence',
    title: 'Can you use screenshots as evidence?',
    description: 'What US federal and California court guidance says, and how to keep screenshots that hold up better.',
    topic: 'Disputes',
    published: '2026-03-23',
    updated: '2026-12-22',
  },
  {
    slug: 'accountability-gap',
    title: 'Why promises get dropped, and what helps',
    description: 'Most broken promises are forgotten, not planned. That changes how you should follow up.',
    topic: 'Following up',
    published: '2026-03-23',
    updated: '2026-12-22',
  },
];

export const formatDate = (iso: string) =>
  new Date(`${iso}T00:00:00Z`).toLocaleDateString('en-US', {
    year: 'numeric',
    month: 'long',
    day: 'numeric',
    timeZone: 'UTC',
  });
