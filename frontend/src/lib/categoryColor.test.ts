import { describe, expect, it } from 'vitest';
import { CATEGORY_PALETTE, categoryColor, categoryTint } from './categoryColor';

describe('categoryColor', () => {
  it('resolves the seeded names to their theme tokens, as before', () => {
    // Unchanged behaviour: the design system defines each colour twice, once per theme,
    // so a token is the only thing that stays right when the theme flips.
    expect(categoryColor('Groceries')).toBe('var(--cat-grocery)');
    expect(categoryColor('eating out')).toBe('var(--cat-dining)');
    expect(categoryColor('  Transport  ')).toBe('var(--cat-transport)');
    expect(categoryColor('Income')).toBe('var(--go)');
  });

  it('resolves a custom category to a token when it picked a palette colour', () => {
    // The one that matters. Without this a user-made category rendered as the fallback
    // grey — the same shade as no category at all — so it looked broken on creation.
    expect(categoryColor('Childcare', '#62B0CE')).toBe('var(--cat-transport)');
    expect(categoryColor('Childcare', '#62b0ce')).toBe('var(--cat-transport)');
  });

  it('shows a colour outside the palette as itself rather than dropping it', () => {
    // It will not theme, but it is what the user chose, and grey would be a lie.
    expect(categoryColor('Odd one', '#123456')).toBe('#123456');
  });

  it('falls back only when there is genuinely nothing to go on', () => {
    expect(categoryColor(null)).toBe('var(--muted)');
    expect(categoryColor(undefined)).toBe('var(--muted)');
    expect(categoryColor('Childcare')).toBe('var(--muted)');
    expect(categoryColor('Childcare', null)).toBe('var(--muted)');
  });

  it('ignores a colour that is not one', () => {
    // The value goes straight into a `style` attribute.
    for (const bad of ['red', '#FFF', '#GGGGGG', 'url(x)', 'expression(1)']) {
      expect(categoryColor('Childcare', bad)).toBe('var(--muted)');
    }
  });

  it('prefers the name over the stored colour, so nothing that looked right moves', () => {
    expect(categoryColor('Groceries', '#123456')).toBe('var(--cat-grocery)');
  });

  it('offers only palette colours that resolve back to a token', () => {
    // A picker entry with no token would theme wrongly the moment it was chosen.
    for (const hex of CATEGORY_PALETTE) {
      expect(categoryColor('Something custom', hex)).toMatch(/^var\(--/);
    }
  });
});

describe('categoryTint', () => {
  it('tints whatever colour was resolved, custom ones included', () => {
    expect(categoryTint('Groceries')).toContain('var(--cat-grocery)');
    expect(categoryTint('Childcare', '#62B0CE')).toContain('var(--cat-transport)');
    expect(categoryTint('Odd one', '#123456')).toContain('#123456');
  });
});
