/**
 * A category's colour, resolved to a CSS variable wherever possible.
 *
 * The backend stores one hex; the design system defines each category colour twice, once
 * per theme (`docs/design/design-system.md`). So a stored hex rendered directly is the
 * light value shown in the dark theme too — legible, but not the colour that was
 * designed. Resolving to the token instead keeps both themes right.
 *
 * Resolution order, and why it is this order:
 *
 * 1. **By name**, for the seeded seven. Unchanged from before custom categories existed,
 *    so nothing that already looked right moves.
 * 2. **By stored hex**, which is what makes a custom category work: the picker offers the
 *    palette, the palette values are exactly these hexes, so a user-made "Childcare" in
 *    transport blue themes exactly like Transport does.
 * 3. **The stored hex itself**, for a colour outside the palette. It will not theme, but
 *    it is what the user chose and showing grey instead would be a lie.
 * 4. **Muted**, only when there is genuinely nothing to go on.
 *
 * Step 2 is the one that matters. Without it every category the user made rendered grey —
 * the same shade the app uses for "uncategorised" — so a new category looked broken from
 * the moment it was created.
 */

const TOKENS = {
  grocery: 'var(--cat-grocery)',
  dining: 'var(--cat-dining)',
  transport: 'var(--cat-transport)',
  fun: 'var(--cat-fun)',
  bills: 'var(--cat-bills)',
  savings: 'var(--cat-savings)',
  health: 'var(--cat-health)',
  income: 'var(--go)',
} as const;

const BY_NAME: Record<string, string> = {
  groceries: TOKENS.grocery,
  'eating out': TOKENS.dining,
  dining: TOKENS.dining,
  transport: TOKENS.transport,
  fun: TOKENS.fun,
  bills: TOKENS.bills,
  health: TOKENS.health,
  income: TOKENS.income,
  savings: TOKENS.savings,
};

/**
 * The light-theme hexes from the design system, which are also exactly what `app/seed.py`
 * writes and what the colour picker offers. Keyed lower-case because a hex typed by hand
 * is as likely to be `#9bc85f` as `#9BC85F`.
 */
const BY_HEX: Record<string, string> = {
  '#9bc85f': TOKENS.grocery,
  '#e8995a': TOKENS.dining,
  '#62b0ce': TOKENS.transport,
  '#db85c6': TOKENS.fun,
  '#9c97b4': TOKENS.bills,
  '#e7c24b': TOKENS.savings,
  '#e58ba0': TOKENS.health,
  '#63c68c': TOKENS.income,
};

/** What the picker offers: the palette, in the order the design system lists it. */
export const CATEGORY_PALETTE: readonly string[] = [
  '#9BC85F',
  '#E8995A',
  '#62B0CE',
  '#DB85C6',
  '#9C97B4',
  '#E7C24B',
  '#E58BA0',
  '#63C68C',
];

const HEX = /^#[0-9a-fA-F]{6}$/;

export function categoryColor(
  name: string | null | undefined,
  color?: string | null,
  fallback = 'var(--muted)',
): string {
  const byName = name ? BY_NAME[name.trim().toLowerCase()] : undefined;
  if (byName) return byName;
  if (color && HEX.test(color)) return BY_HEX[color.toLowerCase()] ?? color;
  return fallback;
}

/** Soft tint used behind category-initial avatars and chips. */
export function categoryTint(name: string | null | undefined, color?: string | null): string {
  return `color-mix(in oklab, ${categoryColor(name, color)} 16%, transparent)`;
}
