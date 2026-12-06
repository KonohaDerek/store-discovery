# Personalization

Part of #46. This is the session-only preference model the owner settled on
2026-12-05. #110 (API), #111 (profile), #112 (controls), #113 (analytics) and
the boost in #47 build against it. #110 is implemented: the API accepts and
validates `preferredCategories` and passes them to a no-op ranking step. #111
is implemented: the app keeps the signal record in
`mobile/lib/personalization/preference_profile.dart` and sends the preferred
categories with each search; until #112 adds the switch, personalization is
always on. The other issues are later work. The OpenSpec change is
[personalization-session-preferences](../openspec/changes/personalization-session-preferences/).

## Signals

Preferences are built only from v1 category IDs: the list in
[domain.md](domain.md#normalized-categories--v1), minus `other`. `other` is
never a preference. Provider raw types are never IDs and never recorded.
Coordinates, areas, store names and free text are never signals.

The app keeps an **accumulated, in-memory signal record**, not a
recomputation from current favorites. Each signal holds:

- its source: a favorite `storeId`, or a recent-search entry;
- the v1 category IDs it adds to;
- the time it was recorded.

| Event | Effect on the record |
| --- | --- |
| Favorite a store | One signal from that `storeId`: +2 for each distinct v1 category of the store, each counted once. Other categories add nothing. |
| Unfavorite a store | That store's signal is removed. |
| A search is added to recent searches | +1 for `interpretation.applied.category` when it is a v1 ID. Without an applied category, +1 for the typed category only when it is exactly a v1 ID. Otherwise nothing. |
| A recent search leaves the list (pushed out of the 5, or replaced by the same search repeated) | Its signal is removed. |
| Clear recent searches | Every recent-search signal is removed. |
| Clear preferences | The record is emptied. Favorites and recent searches are not deleted. Entries already in recent searches no longer count; entries added afterwards do. |

A search signal lives only while its entry is in recent searches, so at most
5 search signals exist. The source is "the category of recent searches"
(#109), and the cap keeps repeated searches from outweighing favorites.

The `storeId` lets an unfavorite remove the right signal. It never leaves the
device as a preference.

### Known limit

After #116 the Google adapter maps result types back to v1 only for
the six categories with a Google nearby type: `food.cafe`,
`food.restaurant`, `food.bar`, `food.bakery`, `health.pharmacy` and
`retail.supermarket`. Result types for the other nine categories come back
unchanged, so favorites from Google rarely carry them. Recent
searches still do.

## Data flow

1. Each search computes the preferred categories from the record:
   total score descending, then most recent signal descending, then category
   ID ordinal ascending. The top 5 are kept.
2. The app sends them as the optional `preferredCategories` query parameter on
   `GET /api/v1/stores/discover`. An empty list omits the parameter. Only v1
   IDs are ever sent.
3. The API validates them (see [api-spec.md](api-spec.md#preferred-categories))
   and passes them to ranking. It does not send them to the provider.

The request still carries `q`, `area` and `lat`/`lng` as before. Preferred
categories add only category IDs.

## Retention

Session-only, like favorites and recent searches. The record lives in memory
and an app restart clears it. Nothing is persisted on the device and nothing
is stored on the server. Privacy rules are in
[security-privacy.md](security-privacy.md#personalization).

## Controls

- Personalization is **on by default**.
- A settings switch turns it off. While off, the signals already in the
  record are kept but not sent, and no new signal is recorded. Removals still
  apply while off: unfavorite, Clear recent searches and Clear preferences.
  Turning it on again sends the kept record plus new signals.
- **Clear preferences** empties the signal record only. Favorites and recent
  searches stay, and only signals recorded after the clear count. The next
  search after a clear has no `preferredCategories` until a new signal arrives.

## Ranking interface

The backend takes preferred categories as a ranking input with these limits:

- The open-state tier always comes first. Preference may only reorder results
  within a tier.
- Preference never removes a result and never changes the provider request.
- Without preferred categories, ordering is byte-for-byte today's
  `openStateThenDistance`. #110 accepts the parameter as a no-op, so ordering
  stays unchanged until #47 lands.

The boost, its `ranking.strategy` value and any `preferenceMatch` reason are
#47.

## Cold start

No record, an empty record, or personalization off → the request has no
`preferredCategories` and ranking is byte-for-byte the current deterministic
ranking.

## Evaluation

- #47 compares baseline and preference ordering offline on fixed provider
  responses.
- #113 adds a `personalized` boolean to search analytics, true when the
  request carried `preferredCategories`, so result → detail
  and detail → navigation rates can be compared between personalized and
  non-personalized searches. It never records the categories or their count.
