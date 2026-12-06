## ADDED Requirements

### Requirement: Session preference signals

The app SHALL keep an in-memory record of preference signals for the current
session only. Each signal SHALL hold its source (a favorite `storeId` or a
recent-search entry), its v1 category IDs and its time. A search signal SHALL
exist only while its entry is in recent searches, so at most 5 search signals
exist. Only v1 category IDs from
`docs/domain.md`, excluding `other`, SHALL be recorded. Provider raw types SHALL
never be recorded.

#### Scenario: Favoriting a store

- **WHEN** the user favorites a store whose categories include two distinct v1 IDs and `other`
- **THEN** the record gains one signal from that `storeId` adding 2 to each of the two v1 IDs and nothing for `other`

#### Scenario: Unfavoriting a store

- **WHEN** the user unfavorites a store
- **THEN** that store's signal is removed from the record

#### Scenario: Recent search with an applied category

- **WHEN** a search is added to recent searches and `interpretation.applied.category` is a v1 ID
- **THEN** the record gains a signal adding 1 to that ID

#### Scenario: Recent search with only a typed category

- **WHEN** a search is added to recent searches, has no applied category and its typed category is exactly a v1 ID
- **THEN** the record gains a signal adding 1 to that ID
- **AND** any other typed category adds nothing

#### Scenario: Recent search leaves the list

- **WHEN** a recent-search entry is pushed out of the 5 entries, or replaced by the same search repeated
- **THEN** that entry's signal is removed from the record

#### Scenario: Clearing recent searches

- **WHEN** the user clears recent searches
- **THEN** every recent-search signal is removed from the record

#### Scenario: App restart

- **WHEN** the app restarts
- **THEN** the record is empty

### Requirement: Preferred categories derivation

The app SHALL rank categories by total score descending, then most recent
signal descending, then category ID ordinal ascending, and SHALL send at most
the top 5 as `preferredCategories`. An empty record SHALL send no parameter.

#### Scenario: More than five categories

- **WHEN** the record scores six categories
- **THEN** the request carries the five highest in that order

#### Scenario: Cold start

- **WHEN** the record is empty
- **THEN** the request has no `preferredCategories` and ranking is byte-for-byte the current ranking

### Requirement: Personalization controls

Personalization SHALL be on by default. While it is off, the app SHALL keep
the signals already in the record, SHALL send no `preferredCategories` and
SHALL record no new signal. Removals SHALL still apply while off: unfavorite,
clear recent searches and clear preferences. Switching it on again SHALL send
the kept record plus new signals. "Clear preferences" SHALL empty the signal
record and SHALL NOT delete favorites or recent searches.

#### Scenario: Switched off

- **WHEN** personalization is off and the user favorites a store and searches
- **THEN** the request has no `preferredCategories` and no signal is recorded

#### Scenario: Switched on again

- **WHEN** the record holds signals, personalization is switched off and then on again
- **THEN** the next search sends the kept record's preferred categories plus any signals recorded after it is on again

#### Scenario: Removal while off

- **WHEN** personalization is off and the user unfavorites a store
- **THEN** that store's signal is removed from the record

#### Scenario: Clear preferences

- **WHEN** the user clears preferences
- **THEN** the next search has no `preferredCategories`
- **AND** favorites and recent searches are unchanged
- **AND** entries already in recent searches no longer count, while entries added afterwards do

### Requirement: preferredCategories wire parsing

`GET /api/v1/stores/discover` SHALL accept `preferredCategories` repeated or
comma-separated. The API SHALL merge both forms in order, trim each token, drop
empty tokens, match v1 IDs ignoring case and canonicalize to the lower-case ID,
de-duplicate keeping the first position, then count. More than 5 IDs, an
unknown ID or `other` SHALL return 400 `INVALID_PREFERRED_CATEGORIES` with a
message that names no value. Aliases such as `cafe` SHALL NOT be accepted;
only canonical v1 IDs match, ignoring case. A parameter with only empty tokens SHALL be
treated as absent.

#### Scenario: Mixed forms and duplicates

- **WHEN** the request has `preferredCategories=Food.Cafe,food.bakery&preferredCategories=food.cafe`
- **THEN** the API uses `food.cafe`, `food.bakery`

#### Scenario: Invalid value

- **WHEN** the request has `preferredCategories=other`
- **THEN** the API returns 400 `INVALID_PREFERRED_CATEGORIES`

#### Scenario: Too many

- **WHEN** the request has six distinct v1 IDs
- **THEN** the API returns 400 `INVALID_PREFERRED_CATEGORIES`

### Requirement: Ranking interface

Preferred categories SHALL only reorder results within an open-state tier. They
SHALL NOT remove a result, move a result across tiers or change the provider
request. Without preferred categories, ordering SHALL be byte-for-byte the
current `openStateThenDistance` ordering.

#### Scenario: Preference never crosses tiers

- **WHEN** a closed store matches a preferred category and an open store does not
- **THEN** the open store still ranks first

### Requirement: Personalization privacy

The API SHALL NOT log or store `preferredCategories` values; it MAY log their
count, and the count SHALL NOT be a metric tag. Analytics SHALL record only a
`personalized` boolean, true when the request carried `preferredCategories`,
never the categories or their count.

#### Scenario: Logged request

- **WHEN** the API logs a discovery request with preferred categories
- **THEN** the log carries at most the count, not the IDs
