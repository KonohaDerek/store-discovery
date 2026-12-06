# API Specification

Base path: `/api/v1`

This is an initial product contract, not yet bound to a specific backend framework.

## GET /stores/discover

Query parameters:
- `q`: optional keyword
- `intent`: optional one-sentence request in zh-TW or English, at most 200
  characters, and never combined with `q`. See [Discovery intent](#discovery-intent).
- `category`: optional normalized category
- `lat`, `lng`: coordinates when location-based
- `radiusMeters`: bounded search radius
- `openNow`: optional normalized filter; when true, only stores with
  `openState: open` are returned
- `area`: manual area alternative
- `cursor`: optional pagination cursor
- `preferredCategories`: optional ranking input, at most 5 v1 category IDs,
  repeated or comma-separated. See [Preferred categories](#preferred-categories).

At least one of `q`, `category` or `intent`, plus usable location/area, must be supplied.

With Google, a category and no `q` goes to nearby search when the category has a
Google type and `lat`/`lng` are given. Otherwise it goes to text search, which
sends the category's English place word, plus `in <area>` when only `area` is
given: `category=food.cafe&area=台北` sends `cafe in 台北`, never `food.cafe`.
A category the adapter does not know is sent unchanged.

### Preferred categories

`preferredCategories` carries the session preferences described in
[personalization.md](personalization.md). The API parses it like this:

1. Merge the repeated and comma-separated forms in order.
2. Trim each token and drop empty ones. Only empty tokens means the
   parameter is absent.
3. Match each token against the v1 IDs in [domain.md](domain.md), ignoring
   case, and use the lower-case ID. Aliases such as `cafe` are not accepted;
   only canonical v1 IDs match.
4. Drop duplicates, keeping the first position, then count.

More than 5 IDs, an unknown ID or `other` returns 400
`INVALID_PREFERRED_CATEGORIES`. The other query checks run first, so a request
that also fails them returns `INVALID_DISCOVERY_QUERY`. Preferred categories
never filter results or change the provider request.

### Response

```json
{
  "items": [
    {
      "storeId": "string",
      "name": "string",
      "categories": ["string"],
      "distanceMeters": 350,
      "openState": "open",
      "addressSummary": "string",
      "location": { "lat": 0, "lng": 0 },
      "source": "provider",
      "reasons": [ { "signal": "categoryMatch", "category": "food.cafe" } ]
    }
  ],
  "nextCursor": null,
  "interpretation": null,
  "ranking": { "strategy": "openStateThenDistance" }
}
```

`interpretation` is `null` unless the request had an `intent`. `reasons` and
`ranking` are described in [Ranking and reasons](#ranking-and-reasons).

### Discovery intent

A deterministic local rules parser (`rules-v1`) turns `intent` into the same
fields a structured request uses. It never calls a model or a paid service.
The response says what it applied and lists every phrase it could not check.

`GET /api/v1/stores/discover?intent=附近適合帶小孩、現在還有開的咖啡店&lat=25.0478&lng=121.5170`

```json
{
  "items": [ { "storeId": "sample-cafe-1", "...": "StoreSummary fields and reasons only" } ],
  "nextCursor": null,
  "ranking": { "strategy": "openStateThenDistance" },
  "interpretation": {
    "parser": "rules-v1",
    "applied": { "category": "food.cafe", "openNow": true, "radiusMeters": null, "q": null },
    "unsupported": [ { "phrase": "適合帶小孩", "reason": "noFactualField" } ],
    "fallback": "none"
  }
}
```

- `applied` holds the values sent to the provider, in the shape of the query
  params. A client can reuse it as a plain structured request.
- Explicit `category`, `openNow` and `radiusMeters` params win over parsed
  values. The parser only fills gaps.
- Location is never read from the text. `lat`/`lng` or `area` stays required,
  and `附近`/`nearby` adds no constraint because results already rank by distance.
- `applied.radiusMeters` means the same as the structured `radiusMeters` param.
  Nearby search and the sample provider enforce it. Google text search uses it
  only as a location bias, so it is not a strict guarantee there.
- `fallback` is `keyword` when no phrase was recognized. The whole trimmed
  text is then sent as `q`, as a plain keyword search would. Otherwise it is `none`.

`unsupported[].reason` is one of:

| Reason | Meaning |
| --- | --- |
| `noFactualField` | No normalized store field backs it, such as kid-friendly, wifi, 插座, 不限時, quiet, pet-friendly, cheap, highly rated, parking, vegetarian or accessible. |
| `timeWindow` | A time other than now, such as 明天, 今晚, 週末, 24小時, tomorrow or tonight. Any open-now phrase in the same text is reported too and not applied, because `openNow` only means now. |
| `negated` | The phrase follows a negator (不, 不要, 不一定, 沒有, 非, 無, not, no, without, …) in the same clause. It is not applied, inverted or guessed. |
| `unusableRadius` | The distance has no `lat`/`lng` to apply to, or falls outside 1–50000 m. |
| `conflicting` | The text names two different categories or two different radii. Neither value is applied. |

A phrase in this list never filters the results.

### Ranking and reasons

The API ranks every provider's results the same way, then says why each item
is in the list. Nothing is inferred, scored by a model or written as free text.

For the worked example above, the one item and the response carry:

```json
{
  "items": [
    {
      "storeId": "sample-cafe-1",
      "name": "North Gate Coffee",
      "categories": ["food.cafe"],
      "distanceMeters": 0,
      "openState": "open",
      "addressSummary": "100 Zhongxiao West Road, Taipei",
      "location": { "lat": 25.0478, "lng": 121.517 },
      "source": "sample",
      "reasons": [ { "signal": "categoryMatch", "category": "food.cafe" } ]
    }
  ],
  "ranking": { "strategy": "openStateThenDistance" }
}
```

`ranking.strategy` names the order of `items`:

| Value | Meaning |
| --- | --- |
| `openStateThenDistance` | Open, then unknown, then closed. Within each, nearest first, and an unknown distance last. Name and `storeId` break ties. |

Without `lat`/`lng`, distance can be unknown or a provider value, so the
order is not a claim that the first result is nearest to the user.

`reasons[]` holds zero or more entries, discriminated by `signal`, in this order:

| Signal | Fields | Given only when |
| --- | --- | --- |
| `categoryMatch` | `category` | The applied category, explicit or from the intent, equals one of the item's `categories`, ignoring case. `category` is the item's own value. |
| `keywordInName` | `keyword` | The applied `q` occurs in the item's `name`, ignoring case. |

- Every reason value is copied from the item or from the applied query. A
  reason never names an `interpretation.unsupported` phrase.
- An empty `reasons` is normal. Google text search, for example, can match on
  data the API does not return. The client then shows no reason.
- Open state and distance are not repeated as reasons. They are on the item,
  and `ranking.strategy` says how they order the list.
- A `category` can be a provider type with no normalized name. A client shows
  only categories it can name.
- Clients ignore an unknown `signal` and an unknown `strategy`. Preference-aware
  ranking (#47) will add values such as `preferenceThenDistance` and a
  `preferenceMatch` signal without changing any field.
- Store detail responses carry no `reasons`.

## GET /stores/{storeId}

Returns normalized store detail including address, hours, contact fields, website, provider attribution and navigation coordinates when available.

## Error contract

```json
{
  "error": {
    "code": "DISCOVERY_PROVIDER_UNAVAILABLE",
    "message": "A safe user-facing message",
    "correlationId": "string"
  }
}
```

Provider-specific errors must not leak directly to mobile clients.

| Code | Status | When |
| --- | --- | --- |
| `INVALID_DISCOVERY_QUERY` | 400 | Missing or invalid params, an `intent` over 200 characters, or `intent` together with `q`. |
| `UNSUPPORTED_DISCOVERY_INTENT` | 400 | The `intent` leaves neither a store type nor a keyword, for example `適合帶小孩的`. Message: "Add a store type or keyword." |
| `INVALID_PREFERRED_CATEGORIES` | 400 | `preferredCategories` has more than 5 IDs, an unknown ID or `other`. The message names no value. |
| `STORE_NOT_FOUND` | 404 | No store has the requested `storeId`. |
| `DISCOVERY_PROVIDER_UNAVAILABLE` | 503 | The store provider failed. |

The API never logs or stores the `intent` text, because it can name a place.
