// ===================================================================
//  What we call the student inside the app. Change it here only:
//  every screen (student, merchant, customer, recipient, team) reads it.
// ===================================================================
export const HERO = {
  ar: { one: 'بطل الطريق', many: 'أبطال الطريق', short: 'بطل' },
  en: { one: 'Road Hero', many: 'Road Heroes', short: 'hero' },
};

// Levels the student climbs with every delivery (shown on the student's home + profile).
// `min` = deliveries needed to reach the level.
export const LEVELS = [
  { min: 0, ar: 'رانر', en: 'Runner', icon: '👟' },
  { min: 5, ar: 'طلقة', en: 'Bullet', icon: '⚡' },
  { min: 20, ar: 'صاروخ', en: 'Rocket', icon: '🚀' },
  { min: 50, ar: 'أسطورة', en: 'Legend', icon: '👑' },
];

export const BRAND = { ar: 'في الطريق', en: 'Fi El Tareeq' };
/** What the logo itself says. Used wherever the name sits in a top bar / browser tab (the X replaces "في" on purpose). */
export const LOGO_TEXT = 'X الطريق';
