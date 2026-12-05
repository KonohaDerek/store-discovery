# Multi-provider discovery evaluation

Status: Proposed (2026-12-05) · Issue: #50 · Builds on: #3, #43

## Decision

Keep one store provider per deployment, and keep Google Places API (New) as that provider. Do not build a parallel union of providers or a production fallback now. No candidate today lets us show a second provider's stores on our Google Maps SDK map with opening hours in Taiwan under terms we can read as clear.

Keep `IStoreProvider` as the seam. Make `storeId` provider-qualified before any second adapter lands. Reopen this decision when a revisit trigger in [section 6](#6-recommendation) fires.

## Scope and method

This is desk research. We have no key for any non-Google provider, so no live query was run against one. Every external page was read on 2026-12-05.

Each claim carries one label:

- **measured**: read from this repository's source at commit `35aab19`.
- **cited**: taken from the official page in [References](#references). Third-party sites were used as leads only and are never cited. Where two official values conflict, both are shown.
- **estimate**: our arithmetic or our reading on top of cited values.

This document gives no coverage percentages. Empirical coverage is a protocol under [Pending measurement](#pending-measurement). Where the verdict depends on how a licence clause is read, the clause and our reading are given and marked **needs legal review**.

## Candidates

| Candidate | Kind | Why it is evaluated |
|---|---|---|
| Google Places API (New) | Hosted API | Incumbent, chosen in #3 |
| Apple Maps Server API | Hosted API | Server-side POI search from a second large map vendor |
| Mapbox Search Box API | Hosted API | POI search from a vendor with its own map stack |
| Foursquare Places API | Hosted API | POI-first vendor with hours and categories |
| Overture Maps Places | Open data, self-hosted | Open licence, no per-call price |
| OSM Nominatim | Public geocoder | Rejected in #3, kept as one row for completeness |

## 1. Coverage comparison

Our contract needs name, categories, location and address for `StoreSummary`, and adds phone, website, hours and a navigation target for `StoreDetail` (measured, `backend/src/StoreDiscovery.Api/Discovery.cs`). A field the provider lacks becomes an explicit unknown. `OpenState` is derived from hours, or is `closed` for a permanently closed business, and `DiscoveryRanking.Rank` sorts open, then unknown, then closed (measured).

### Fields a provider documents

All rows are cited unless marked.

| Provider | Name, address, location | Category | Phone, website | Hours and open state | Evidence |
|---|---|---|---|---|---|
| Google | Yes | `types` | `nationalPhoneNumber`, `websiteUri` | `currentOpeningHours.openNow`, `regularOpeningHours` | [G1] |
| Apple | Yes | `poiCategory`, on search results only | Not in the `Place` schema | Not in the `Place` schema, so open state is always unknown (estimate) | [A2], [A3] |
| Mapbox | Yes | `poi_category`, `brand` | Shown only inside a `metadata` example, not in the field table | `open_hours` shown only in the same example. The `open_now` filter works "if available". | [M1] |
| Foursquare | Yes | `categories` | `tel`, `website` (Pro fields) | `hours`, which includes `open_now` (Premium field) | [F2] |
| Overture | `names`, `addresses`, geometry | `basic_category`, `taxonomy` | `phones`, `websites` | None. `operating_status` "is not an indication of opening hours". | [O1] |
| OSM Nominatim | Geocoder, not a POI search service | Not evaluated | Not evaluated | Not evaluated | [N1] |

Each provider has its own category taxonomy. The mapping to the v1 categories lives inside `GooglePlacesProvider` (`NormalizeCategories`), so a second provider needs its own mapping (measured).

### Region, language and result limits

| Provider | Taiwan and language | Result cap and paging | Evidence |
|---|---|---|---|
| Google | Taiwan is not a Prohibited Territory. `zh-TW` is a supported language. The coverage page has no Places column. Without `languageCode` the API returns `en`, and our adapter sends no `languageCode` (measured). | Nearby Search: 1 to 20, no page token. Text Search: 20 per page, "a maximum of 60 results across all pages". | [G2], [G6], [G7], [G8] |
| Apple | No region list for the Maps Server API. The DPLA says the service "may not be available in all countries, regions, or languages". No `zh-TW` statement found. | Paging with `pageToken` and `nextPageToken`. No cap documented. | [A4], [A6] |
| Mapbox | "The Search Box API supports the United States, Canada, and Europe." No Chinese query language is listed. | "up to 10" (25 for `/category`). "Pagination is not available". | [M1] |
| Foursquare | No Taiwan statement was read. | `limit` 1 to 50, default 10. | [F1] |
| Overture | About 88 million places worldwide. Country-level figures are "in progress". No Taiwan figure. Docs warn of "duplicates, a high junk rate, and low property completeness". | None. We would host the data. | [O2] |

What this means (estimate):

- Mapbox is out on coverage alone, because Taiwan is outside its supported geographies.
- Apple and Overture cannot supply an open state from hours. Overture's `operating_status` could at most mark a permanently closed store as closed. In a merged list, ranking puts every one of their stores under every open Google store, whatever the distance.
- Foursquare is the only candidate with hours, phone and website. Its Taiwan coverage is unknown until sampled.

## 2. Cost comparison

Prices are USD per 1,000 at the first paid tier. All rows are cited unless marked.

| Provider | Discover | Detail | Free allowance | First paid tier | Billing unit | Quota or rate limit | Evidence |
|---|---|---|---|---|---|---|---|
| Google | Nearby Search Enterprise, Text Search Enterprise | Place Details Enterprise | 1,000 per SKU per month | $35.00 search, $20.00 detail | Billable event "Successful request for Enterprise fields", counted monthly per billing account | A per-minute limit "per API method per project". No public number. | [G3], [G4], [G5] |
| Apple | `/v1/search` | `/v1/place/{id}` | "up to 25,000 service calls per day per team", shared with MapKit JS. Developer Program is 99 USD per year. | No published paid tier. DPLA 2.8 lets Apple charge fees later. | Service call | HTTP 429 over the daily quota | [A1], [A5], [A6] |
| Mapbox | `/category`, `/forward` per request. `/suggest` and `/retrieve` per session. | `/retrieve` | Conflict on one page. Visible table: 50,000 requests and 500 sessions. Structured data: 25,000 requests and 2,500 sessions. | Visible: $1.00 per request, $3.00 per session ("Introductory preview pricing"). Structured data: $1.70 and $11.50 ("standard"). | Request or session | 10 requests per second | [M1], [M2] |
| Foursquare | Place Search | Place Details | Pro: conflict on official pages, "up to 10,000 free calls" against "500 free Pro calls" from 2026-06-01. Premium: none. | Pro $15.00. Premium $18.75. A call that asks for `hours` bills as Premium. | Call | 50 QPS on pay-as-you-go | [F3], [F4], [F5] |
| Overture | Self-hosted query | Self-hosted lookup | Not applicable | No per-call price. Cost is ingest, a geo index and a monthly refresh (estimate). No download cost is stated. | Not applicable | Not applicable | [O2], [O3] |
| OSM Nominatim | Public instance | Public instance | Free | Not applicable | Not applicable | "an absolute maximum of 1 request per second" | [N1] |

Our field mask bills at Enterprise. The Google data-fields table marks `currentOpeningHours`, `regularOpeningHours`, `nationalPhoneNumber` and `websiteUri` as Enterprise, and a request "is billed at the highest SKU rate among the fields requested" (cited, [G1], [G3]). Google does not say how a sub-field such as `currentOpeningHours.openNow` bills. We assume the parent field's SKU (estimate). Without those four fields, search would bill at Pro, $32.00 with 5,000 free, and detail at Pro, $17.00 with 5,000 free (cited, [G4]). Dropping hours is not an option, because open state is the first ranking key.

### Worked scenario (estimate)

Assume 50,000 discover and 10,000 detail calls per month, with all discover calls on Nearby Search. Prices are first-tier list prices after free allowances.

| Option | Calculation | Monthly cost |
|---|---|---|
| (a) Google only | 49,000 × $35.00 / 1,000 = $1,715. Plus 9,000 × $20.00 / 1,000 = $180. | $1,895 |
| (b) Google, then Foursquare Premium on failure | $1,895, plus $18.75 / 1,000 for each discover call that falls back. Premium has no free tier. Detail never falls back (section 5), and a detail call on a Foursquare ID replaces a Google detail call rather than adding one. At a fallback share `f` of 50,000 discover calls, the extra cost is at most `f` × $937.50. | $1,895 + `f` × $937.50 |
| (c) Parallel union of Google and Foursquare Premium | Discover hits both. $1,715 + 50,000 × $18.75 / 1,000 = $2,652.50. Detail is routed by ID prefix, so it is not doubled. It costs $168.75 (1,000 free on Google, 9,000 on Foursquare) to $187.50 (all on Foursquare) depending on the split. | About $2,821 to $2,840 |

Two costs sit outside the table:

- **A failed primary may still bill.** Google bills a "Successful request". A Google 5xx is therefore not an Enterprise event. A client-side timeout on a request that Google completed probably is (estimate, needs a billing report to confirm).
- **Fallback adds latency.** The worst case for option (b) is the primary's full timeout plus the fallback's latency.

Apple would fit inside its free quota at this volume, since 60,000 calls a month is about 2,000 a day. Apple is excluded on licensing in section 3, and Mapbox on coverage in section 1.

## 3. Licensing compatibility

Our map is the Google Maps SDK on iOS and Android (measured, `google_maps_flutter` in `mobile/pubspec.yaml`). That map decides most of this table.

| Provider | On our Google map | In one list with Google results | Store or cache content | Persist the provider ID | Attribution | Clause |
|---|---|---|---|---|---|---|
| Google | Yes | No clause bars it (estimate). Content must be visually distinguished and attributed. **Needs legal review** for dedup, see below. | No, except latitude and longitude for up to 30 days | Yes, indefinitely | Google Maps logo, or the text "Google Maps" where space is limited, in the same container | [G9] ToS 3.2.3(b), (c), (e), (g). [G10] SST 3, 15.1 to 15.3. [G11] |
| Apple | No. Map Data is displayed "only on an Apple map". | No. Map Data may not surface "without displaying the corresponding Apple map". | Only "on a temporary and limited basis", with no time limit. **Needs legal review.** | Not stated. **Needs legal review.** | Keep Apple's notices | [A6] Att. 6 §2.1, §2.4, §2.5 |
| Mapbox | No. POI Results only "in conjunction with a Mapbox Map". | No, for the same reason | No | Mapbox Feature IDs may be stored, under a clause headed "Location Details API". **Needs legal review** for Search Box `mapbox_id`. | Mapbox logo | [M3] §1.4.1, §1.9, §2.7.2, §2.7.5, §2.7.6 |
| Foursquare | Not addressed by any page read. **Needs legal review.** | The AUP bars "Combine, blend, or commingle datasets with" Foursquare Services, "to the extent incorporated" into the agreement. **Needs legal review.** | Pay-as-you-go: "no caching permitted". Enterprise: 24-hour on-device only. | `fsq_place_id`: "unlimited caching" | "Powered by Foursquare" on any screen with Places Data | [F6] 2.1 to 2.5. [F7]. [F8] |
| Overture | Yes, open licence | Yes on Overture's side | Yes | Yes | Optional citation. Some sources require their own, and Foursquare-sourced rows carry a NOTICE file. | [O4] CDLA-Permissive-2.0, Apache-2.0, CC0 per source |
| OSM Nominatim | ODbL data. Derived data "only under the same license". | Share-alike risk | Results "must be cached on your side" | Not evaluated | Required | [N1] |

Clause quotes and our reading:

- **Google ToS 3.2.3(e)** "Customer will not ... display or use Places content on a non-Google Map." This binds Google content, not other content on a Google map (estimate).
- **Google ToS 3.2.3(g)** "Customer will not modify any of the Google Maps Core Services' search results." Dropping a Google result as a duplicate, or reordering it among other providers' results, could be read as modifying search results. The ranking that already runs today (#49) raises the same question. **Needs legal review.**
- **Google ToS 3.2.3(c)** "Customer will not create content based on Google Maps Content." An in-request match that reads a Google name and location and stores nothing is our lowest-risk reading. A persisted crosswalk from a Google place ID to another provider's ID is a stored output of that match. **Needs legal review.**
- **Google Places policies** "Visually distinguish Google Maps Platform Content from other content" and "Don't misrepresent Google Maps by attributing it with non-Google Maps Platform content." A mixed list needs attribution on each item.
- **Apple DPLA 2.8** "only for use on Apple-branded products." Our Android app would show Apple data. No clause names the Maps Server API with Android. **Needs legal review.**

Only Google and Overture permit display on our Google map. Apple and Mapbox require their own map. Foursquare is silent on the map and may bar commingling (estimate).

## 4. Entity deduplication strategy

This is a design only. Nothing in this section is implemented.

**Identity.** The public `storeId` becomes an opaque, provider-qualified string, `{provider}:{providerStoreId}`, for example `google:ChIJ...`. A bare legacy ID resolves against the provider that issued legacy IDs in that deployment, so existing deep links and share links keep working. That is `sample:` where `StoreDiscovery:Provider` is unset (measured, `Program.cs`) and `google:` where it is set to Google. Which provider production runs is a deployment fact this repository does not record (unverified). Changing the format of an existing field is a semantic change under the `/api/v1` compatibility policy in `docs/domain.md`, so it ships as the coordinated migration the OpenSpec proposal in section 6 describes. `StoreReference.canonicalStoreId` from `docs/database.md` is introduced only when a persisted use case exists, and only if every source's terms allow the crosswalk.

**Matching** runs inside one request and is deterministic. Nothing from it is stored, because the caching policy (#43) allows no response or memory cache. Two records are the same store when they pass the candidate gate and either check 4 or checks 2 and 3:

1. Candidate gate: the two locations are at most 75 m apart. This threshold is a guess. The sampling under Pending measurement tunes it.
2. Normalized names match. Normalization folds case and full-width characters, folds Traditional and Simplified Chinese, strips punctuation, and strips branch suffixes such as 店 and 分店. A match is similarity above a threshold or containment of one name in the other.
3. The v1 category sets intersect.
4. An equal E.164 phone number is a strong match, unless more than one record in the page carries it, as a chain hotline does. An equal website host is not, because chain branches and mall tenants share one.

**Ambiguous cases keep both records.** These cases are chain branches, mall tenants, shared coordinates, and renamed or moved stores. A false merge hides a real store, so it is worse than a duplicate.

**Merge rule.** The record from the higher-precedence provider wins whole. No fields are blended. That rule avoids blending fields and removes the need for field-level provenance. It does not settle whether deriving the match itself from Google name and location data is allowed under ToS 3.2.3(c). That question stays open and **needs legal review**, as section 3 says. `Source` and the attribution of the merged item come from the winning record.

**Paging limit.** Paging is not implemented. `DiscoveryQuery.Cursor` is unused and `NextCursor` is always null (measured). Matching is therefore within one page only. A store that one provider returns on page 1 and another on page 2 stays duplicated across pages.

## 5. Provider precedence and fallback

This is a design only, as a `CompositeStoreProvider : IStoreProvider` that `Program.cs` would register in place of a single provider.

| Option | What it does | Main cost |
|---|---|---|
| (a) One provider per deployment or region | The operator picks the provider in configuration, as `StoreDiscovery:Provider` does today. | No resilience gain |
| (b) Sequential fallback | Call the primary. On a classified failure, call the secondary. Return provider-qualified IDs. | Worst-case latency adds up. A failed primary may still bill. |
| (c) Parallel union with dedup | Call every provider and merge with section 4. | Every discover call bills at each provider. Licensing in section 3 blocks every hosted candidate. |

Failure classes for option (b):

| Primary outcome | Rule |
|---|---|
| Timeout, 5xx, 429 or quota error, billing error, malformed payload | Fall back |
| Successful empty result | Do not fall back. An empty area is a real answer. |
| Request cancelled by the caller | Do not fall back |
| Detail returns 404 | Return 404. Detail never crosses providers. |
| Missing key or configuration error | Never fall back. Fail startup or return 503. Never fall back to sample fixtures in production. |

Classify a billing error and a key error by the provider's error reason, not by status code alone. Both are authorization failures, and a status code alone may not tell them apart (estimate).

Rules that hold for options (b) and (c):

- `GetDetailAsync` routes by the ID prefix to the provider that issued the ID.
- A partial result is signalled in the response, so the client can say that a source is missing. `DiscoveryResponse` has no partial or source-status field today (measured, `Discovery.cs`), so this needs an API contract extension, for example a list of the sources that failed.
- The composite has one total time budget. A per-provider circuit breaker skips a provider after repeated classified failures and probes it again after a cool-down.
- `DiscoveryRanking.Rank` runs in `Program.cs` on whatever list the provider returns, so a merged list already gets one order (measured). Providers without hours produce unknown open state and rank below every open store from a provider with hours (estimate).
- Paging needs one cursor per provider inside the opaque `NextCursor`.
- `storediscovery.provider.requests` gains a bounded `provider` tag. Tags never carry coordinates.
- The fallback path never reads cached content, because no content is cached (#43).

## 6. Recommendation

| Option | Coverage | Cost | Licensing | Verdict |
|---|---|---|---|---|
| (a) Google only | Hours, phone and website. `zh-TW` available. | $1,895 per month in the scenario | Clear, except ToS 3.2.3(g) for today's ranking, which needs legal review | **Go**, current state |
| (b) Google with fallback | Only Foursquare could serve as the fallback, and its Taiwan coverage is unknown | Adds up to `f` × $937.50 and latency | Foursquare map use and commingling need legal review | **No-go now** |
| (c) Parallel union | Same as (b) | About 1.5 times option (a) | Blocked for Apple and Mapbox, unclear for Foursquare, Google 3.2.3(g) needs review | **No-go now** |

**Keep now:**

- `IStoreProvider` is the seam. A second adapter plugs in behind it.
- Provider-qualified `storeId` is the precondition for any second adapter. It needs an OpenSpec proposal, because it touches favorites, deep links and share links.

**Revisit triggers.** Reopen this decision when one of these fires:

1. Google Places spend passes the monthly budget the owner sets in Cloud Billing.
2. The coverage protocol under Pending measurement shows a gap in a target market. A gap means a candidate returns matched stores at points where Google returns none.
3. An availability SLO for the discover route exists, and the provider error rate breaches it.
4. The mobile map changes from the Google Maps SDK.

**Evidence a future go must meet:**

- A material coverage or resilience gain in live matched queries, measured with the protocol below.
- A presentation model that legal review confirms for every source involved.

**Follow-up issues**, filed only when a trigger fires:

1. OpenSpec proposal: provider-qualified `storeId` with the legacy `google:` rule.
2. A second adapter for the candidate that met the evidence bar.
3. `CompositeStoreProvider` for the chosen option, with the tests listed below.

**Related finding, not gated on a trigger.** `GooglePlacesProvider` sends no `languageCode`, so Google returns English names and addresses by default (measured and cited, [G7]). For a Traditional Chinese baseline (#22), sending `languageCode: zh-TW` is a one-provider fix worth its own issue.

## What a "go" would have to change

| Area | Today (measured) | Change for a go |
|---|---|---|
| Provider selection | `Program.cs` registers one `IStoreProvider` from `StoreDiscovery:Provider`, which defaults to the `sample` fixtures when unset. No registry, composite or fallback. | Register a `CompositeStoreProvider`. Fail startup in production when no provider is configured. |
| Failure | `StoreProviderException` becomes 503 `DISCOVERY_PROVIDER_UNAVAILABLE`, so the API fails closed | Classify failures as in section 5 |
| Identity | `storeId` is the raw Google place ID | Provider-qualified ID with the legacy rule. Mobile favorites, deep links, share links and map markers key on it. |
| Attribution | `Source` is one string. `StoreDetail.Attribution` is "Google Maps". `StoreSummary` has no attribution. The navigation target is a Google Maps URI. | Attribution on each item. A navigation target for each provider. |
| Caching | No response or memory cache (#43). Only the Google ID, and location for up to 30 days. | Dedup in-request only. A crosswalk holds provider IDs only, as `StoreReference`. |
| Ranking | `DiscoveryRanking.Rank` orders any provider's list | Decide how unknown open state from hours-less providers ranks |
| Partial results | `DiscoveryResponse` carries `Items`, `NextCursor`, `Interpretation` and `Ranking`. No partial or source-status field. | Extend the contract with a source-status field, and have mobile tell the user when a source is missing |
| Paging | `Cursor` unused, `NextCursor` null | A cursor for each provider |
| Categories | Mapping inside `GooglePlacesProvider` | A mapping for each provider |
| Metrics | `storediscovery.provider.requests` uses operation `google-discover` and `google-detail` | A bounded `provider` tag |

Existing tests are `GooglePlacesProviderTests`, `ProviderErrorTests`, `CachingPolicyTests` and `DiscoveryRankingTests`, plus the mobile api-client, smoke, deep-link and store-link tests. None covers two providers. A go needs tests for:

- prefixed-ID routing in `GetDetailAsync`, including a bare legacy ID
- dedup matches and the ambiguous cases that must stay separate
- attribution on each item in a mixed list
- each fallback rule, including no fallback on an empty result and on a configuration error
- the order of a merged list
- mobile favorites and deep links that carry a prefixed ID

## Pending measurement

These items need a non-Google key, a data download, billing data or legal input. None blocks this decision.

- **Live coverage and field fill for Apple, Mapbox and Foursquare.** These need keys. Overture needs a data download. Protocol: pick N fixed Taipei points and run every v1 category at each, with the same radius, language and fields on every provider. Compare result counts, field fill rate, and name and location agreement against Google.
- **The real Google SKU tier.** Read it from a billing report after a counted run. A Google key exists, but billing data is in the owner's Cloud console.
- **Dedup thresholds.** Tune the 75 m gate and the name threshold from sampled pairs.
- **Legal review** of every clause this document marks **needs legal review**.

## References

All pages were accessed 2026-12-05.

- [G1] Places API data fields and SKUs. https://developers.google.com/maps/documentation/places/web-service/data-fields
- [G2] Google Maps Platform Prohibited Territories. https://cloud.google.com/maps-platform/terms/maps-prohibited-territories
- [G3] Places SKU details. https://developers.google.com/maps/billing-and-pricing/sku-details/places
- [G4] Google Maps Platform pricing list. https://developers.google.com/maps/billing-and-pricing/pricing
- [G5] Places API usage and billing. https://developers.google.com/maps/documentation/places/web-service/usage-and-billing
- [G6] Google Maps Platform FAQ, supported languages. https://developers.google.com/maps/faq
- [G7] Nearby Search (New). https://developers.google.com/maps/documentation/places/web-service/nearby-search
- [G8] Text Search (New). https://developers.google.com/maps/documentation/places/web-service/text-search
- [G9] Google Maps Platform Terms of Service. https://cloud.google.com/maps-platform/terms
- [G10] Google Maps Platform Service Specific Terms. https://cloud.google.com/maps-platform/terms/maps-service-terms
- [G11] Places API policies. https://developers.google.com/maps/documentation/places/web-service/policies
- [A1] Apple Maps Server API. https://developer.apple.com/documentation/applemapsserverapi
- [A2] Apple Maps Server API, Place. https://developer.apple.com/documentation/applemapsserverapi/place
- [A3] Apple Maps Server API, SearchResponse.Place. https://developer.apple.com/documentation/applemapsserverapi/searchresponse/place
- [A4] Apple Maps Server API, search. https://developer.apple.com/documentation/applemapsserverapi/-v1-search
- [A5] Apple Developer Program, what's included. https://developer.apple.com/programs/whats-included/
- [A6] Apple Developer Program License Agreement. https://developer.apple.com/support/terms/apple-developer-program-license-agreement/
- [M1] Mapbox Search Box API. https://docs.mapbox.com/api/search/search-box/
- [M2] Mapbox pricing. https://www.mapbox.com/pricing
- [M3] Mapbox Product Terms, last updated 2026-10-20. https://www.mapbox.com/legal/product-terms
- [F1] Foursquare Place Search. https://docs.foursquare.com/fsq-developers-places/reference/place-search
- [F2] Foursquare response fields. https://docs.foursquare.com/fsq-developers-places/reference/response-fields
- [F3] Foursquare pricing. https://foursquare.com/pricing/
- [F4] Foursquare upcoming changes. https://docs.foursquare.com/developer/reference/upcoming-changes
- [F5] Foursquare rate limits. https://docs.foursquare.com/fsq-developers-places/reference/rate-limits
- [F6] Foursquare Places API license agreement, last updated 2024-02-29. https://foursquare.com/legal/terms/apilicenseagreement/
- [F7] Foursquare usage guidelines. https://docs.foursquare.com/fsq-developers-places/reference/usage-guidelines
- [F8] Foursquare Places API acceptable use policy. https://foursquare.com/legal/enterprise/places-api/aup/
- [O1] Overture Places schema. https://docs.overturemaps.org/schema/reference/places/place/
- [O2] Overture Places guide. https://docs.overturemaps.org/guides/places/
- [O3] Overture release calendar. https://docs.overturemaps.org/release-calendar/
- [O4] Overture attribution. https://docs.overturemaps.org/attribution/
- [N1] Nominatim usage policy. https://operations.osmfoundation.org/policies/nominatim/ and OpenStreetMap copyright. https://www.openstreetmap.org/copyright
