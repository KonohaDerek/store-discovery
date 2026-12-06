## Why
The intent parser emits `food.bar`, both provider adapters map it and the
Google category table has a row for it, yet the "Normalized categories — v1"
list in `docs/domain.md` leaves it out. Issue #110 will validate
`preferredCategories` against that list, so it would reject a category the
parser already emits.

## What Changes
- Add `food.bar` to the v1 list in `docs/domain.md`, between `food.cafe` and
  `food.bakery`. The list then holds the 15 Google table keys plus `other`.

## Impact
- Affected docs: `docs/domain.md` only. No code, API or test changes.
- The docs-to-code parity test belongs to #110/#115.
