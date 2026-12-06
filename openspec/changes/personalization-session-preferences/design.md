## Context

Favorites (#27) and recent searches (#28) are session-only and live in
memory on the search screen. Discovery ranks every provider's results by
`openStateThenDistance` (#49). The v1 category list is in `docs/domain.md`.
`docs/personalization.md` is the readable spec; this design records why.

## Goals / Non-Goals

**Goals:** one rule each for signals, weights, controls, the wire format and
the ranking limits, so #110–#113 and #47 cannot diverge.

**Non-Goals:** the boost itself and any `preferenceMatch` reason (#47);
persistence, accounts or sync; any model-based inference.

## Decisions

- **Accumulated signal record, not a recomputation from current favorites.**
  Each signal holds its source (a favorite `storeId` or a recent search), its
  v1 categories and its time. Preferred categories are computed from the
  record. A pure derivation from current favorites would refill right after
  "Clear preferences", so #112's "clear, then the next search has no
  parameter" could not hold.
- **Weights.** A favorite adds 2 per distinct v1 category of the store; a
  recent search adds 1 for its applied category. A favorite is a stronger
  statement than one search.
- **Clear preferences empties the record only.** Favorites and recent
  searches are user data with their own clear actions.
- **Off means no sending and no collection, not a clear.** While off, the
  record is kept but not sent and no new signal is recorded. Removals
  (unfavorite, clear recent searches, clear preferences) still apply. Turning
  it on again sends the kept record plus new signals. Emptying the record is
  "Clear preferences" alone, so the two controls stay distinct.
- **Total order for the top 5.** Score, then latest signal, then category ID
  ordinal, so the same record always sends the same parameter.
- **Strict wire parsing.** An unknown ID, `other` or more than 5 is a 400, not
  a silent drop, so a client bug shows up in tests.

## Risks / Trade-offs

- After #116 only categories with a Google nearby type map back from result
  types, so favorites from Google rarely carry the other categories. Recent
  searches still do.
- Preferred categories travel in the GET query string, which access logs
  outside the app can capture. This is the same residual risk
  `docs/analytics.md` records for `q`, `area`, `lat` and `lng`.
