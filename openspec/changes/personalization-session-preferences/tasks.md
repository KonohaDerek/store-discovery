## 1. Spec (#109)

- [x] 1.1 Add `docs/personalization.md` with signals, data flow, retention, controls, ranking interface, cold start and evaluation
- [x] 1.2 Add a Personalization section to `docs/security-privacy.md`
- [x] 1.3 Add `preferredCategories` and `INVALID_PREFERRED_CATEGORIES` to `docs/api-spec.md`
- [x] 1.4 Link #109–#113 under #46 in `docs/roadmap.md`

## 2. API (#110)

- [x] 2.1 Parse `preferredCategories` per the wire rules and return 400 `INVALID_PREFERRED_CATEGORIES` on invalid input
- [x] 2.2 Never record preferred category values: #110 adds no log line and no count log; any later app log or trace may carry only the count; no metric uses the values or the count as a tag
- [x] 2.3 Keep ordering byte-for-byte unchanged until #47 adds the boost

## 3. Mobile profile (#111)

- [x] 3.1 Record favorite and recent-search signals in a session-only in-memory record
- [x] 3.2 Derive the top 5 preferred categories and send them on discover requests

## 4. Mobile controls (#112)

- [ ] 4.1 Add the on-by-default personalization switch; while off, keep the record but send no parameter and record no new signal, still apply removals (unfavorite, clear recent searches, clear preferences), and send the kept record plus new signals when on again
- [ ] 4.2 Add "Clear preferences", which empties the record only

## 5. Analytics (#113)

- [ ] 5.1 Record a `personalized` boolean on search events, never categories or their count
