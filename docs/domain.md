# Domain Model

## DiscoveryQuery
- query: optional free text
- category: optional normalized category
- latitude/longitude OR area
- radiusMeters
- openNow
- locale
- cursor

A request must contain usable discovery intent and a usable location/area.

## DiscoveryIntent
An optional one-sentence request parsed into `DiscoveryConstraints`: category,
openNow, radiusMeters and q. Those are the only fields a request can already
set, so the parse cannot invent a store attribute.

A phrase with no normalized field behind it (kid-friendly, wifi, quiet, …), a
time other than now, a negated phrase, an unusable distance or a conflicting
value is reported as unsupported with a reason. It is never applied as a
filter or guessed from other data. The parser emits only the categories both
provider adapters map: food.cafe, food.restaurant, food.bar, food.bakery,
health.pharmacy and retail.supermarket. A test pins this list to the Google
nearby-search mapping.

## Normalized categories — v1
- food.restaurant
- food.cafe
- food.bar
- food.bakery
- retail.convenience
- retail.supermarket
- retail.shopping
- health.pharmacy
- health.clinic
- service.beauty
- service.laundry
- service.automotive
- leisure.entertainment
- leisure.fitness
- lodging.hotel
- other

Provider categories are adapter input, never public API categories. Unknown provider types map to the closest accepted category only when deterministic; otherwise `other`.

The Google adapter keeps one table from each normalized category to its Google
nearby type, when it has one, and its English text-search word. Nearby routing,
the text query and mapping Google nearby types back to categories all read that
table. A category with no nearby type has no reverse mapping yet, so its Google
result types come back unchanged.

## StoreSummary
- storeId: opaque Store Discovery identifier/reference
- name
- categories[]
- location
- addressSummary
- distanceMeters
- openState: open | closed | unknown
- source
- reasons[]: RankingReason, in discovery responses only

## RankingReason
Why a discovery result is in the list: `categoryMatch` (the store's own
category equals the applied category) or `keywordInName` (the store's name
contains the applied keyword). Every reason value is copied from the store or
from the applied query, never inferred, so a reason cannot name an attribute
the store data lacks. A discovery response also names its order once in
`ranking.strategy`; today that is `openStateThenDistance` for every provider.

## StoreDetail
StoreSummary plus:
- fullAddress
- businessHours
- phone
- website
- navigationTarget
- attribution

Unknown data stays unknown; it must never be synthesized as fact. Providers
that cannot determine current opening state return unknown; openNow=true
excludes both unknown and closed results rather than guessing.

## Compatibility
Public mobile contracts are versioned under `/api/v1`. Additive optional fields are preferred. Breaking semantic/schema changes require a new API version or an explicit coordinated migration.
