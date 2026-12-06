## Why

#46 needs a preference model before #110 (API), #111 (profile), #112 (controls),
#113 (analytics) and #47 (boost) can be built. Without one written spec each
issue would fill the same gaps differently: which categories count, how a
favorite and a recent search are weighed, what "clear" removes, and what the
API does with the values. The owner settled every decision on 2026-12-05.

## What Changes

- The app keeps a session-only, in-memory record of category signals from
  favorites and recent searches, and derives at most 5 preferred v1 category IDs.
- `GET /api/v1/stores/discover` accepts an optional `preferredCategories`
  ranking input. Invalid values return 400 `INVALID_PREFERRED_CATEGORIES`.
- Personalization is on by default, can be switched off, and its preferences
  can be cleared without touching favorites or recent searches.
- Preference may only reorder results within an open-state tier. Without
  preferences, ranking is unchanged.
- Analytics records only whether a search was personalized.

## Capabilities

### New Capabilities

- `personalization`: session preference signals, the `preferredCategories`
  contract, user controls, ranking limits and privacy.

### Modified Capabilities

None.

## Impact

- Docs: new `docs/personalization.md`; `docs/api-spec.md`,
  `docs/security-privacy.md` and `docs/roadmap.md` (#109).
- Backend discovery endpoint parsing (#110), ranking (#47).
- Mobile search screen state and settings (#111, #112).
- Mobile analytics schema (#113).
