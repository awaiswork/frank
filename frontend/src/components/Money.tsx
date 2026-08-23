import { useMoney } from '../lib/useMoney';

type Tone = 'default' | 'go' | 'over' | 'muted';

/**
 * A figure in the reader's own reporting currency.
 *
 * The currency is read here rather than passed in, so the several dozen places that
 * render an amount do not each have to hold the user object to print a symbol. Anything
 * in a *different* currency does not belong in this component — see `useMoney().foreign`,
 * which marks it with an ISO code precisely so it cannot be mistaken for this.
 */
export function Money({
  cents,
  signed = false,
  tone = 'default',
  className = '',
}: {
  cents: number;
  signed?: boolean;
  tone?: Tone;
  className?: string;
}) {
  const money = useMoney();
  const toneClass: Record<Tone, string> = {
    default: 'text-ink',
    go: 'text-go',
    over: 'text-over',
    muted: 'text-muted',
  };
  return (
    <span className={`num ${toneClass[tone]} ${className}`}>{money.format(cents, { signed })}</span>
  );
}
