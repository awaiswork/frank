import { categoryColor, categoryTint } from '../lib/categoryColor';

/** A rounded-square initial chip tinted to the category colour (design §lists). */
export function CategoryAvatar({
  initial,
  category,
  color = null,
  size = 38,
}: {
  initial: string;
  category: string | null;
  /** The stored hex. Without it a user-made category renders the same grey as one
   *  with no category at all. */
  color?: string | null;
  size?: number;
}) {
  return (
    <div
      className="grid shrink-0 place-items-center font-bold"
      style={{
        width: size,
        height: size,
        borderRadius: Math.round(size * 0.26),
        fontSize: Math.round(size * 0.4),
        color: categoryColor(category, color),
        background: categoryTint(category, color),
      }}
    >
      {initial}
    </div>
  );
}
