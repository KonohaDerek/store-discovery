# Security & Privacy Baseline

## Location
- Ask for device location only when the user invokes location-dependent discovery.
- Denial must preserve manual-area discovery.
- Do not persist precise user location by default.
- Do not place raw precise coordinates in normal logs, traces, analytics or error messages.
- Product analytics may record only the event schema in [analytics.md](analytics.md),
  which a test enforces.
- Any future location history requires a new explicit product/privacy decision.

## Recent searches
- Recent searches are session-only and retain only keyword, category and
  manually entered area.
- Device coordinates are never included in recent-search history.
- History is limited to five entries and can be cleared from the search screen.

## Personalization
- Preferences are session-only, in memory, built from v1 category IDs only,
  and cleared on app restart. See [personalization.md](personalization.md).
- Personalization is on by default. While it is off, no preference is sent
  and no new signal is recorded; signals already in the record are kept and
  removals still apply. "Clear preferences" empties the record at any time.
- Preferred category IDs leave the device in the discovery GET query string
  by design. Nothing else is added to the request.
- The API never logs or stores the values, only their count, and the count is
  never a metric tag. Logs outside the app can still capture the query
  string; see the [residual risk](analytics.md#residual-risk).
- Analytics records only whether a search was personalized, never the
  categories or their count.

## Secrets
- Never commit API keys, tokens, signing material or service credentials.
- Repository contains only variable names/examples.
- Local/CI/staging/production secrets are injected externally.
- Mobile applications must not contain privileged backend/provider secrets.

## Dependencies
- Dependencies are pinned, scanned for known vulnerabilities and checked against a license allowlist in CI. See [supply-chain.md](supply-chain.md) for the policy, exceptions and fix deadlines.

## Provider data
- Follow provider attribution, caching, storage and display terms.
- Google Places content must not be mirrored into an internal place database.
- Persist provider identifiers only where provider terms allow.

## API
- Validate all external input.
- Bound radius/page sizes.
- Apply provider timeouts and resilience controls.
- Normalize upstream errors.
- Discovery and store-detail endpoints allow 60 requests per minute per remote
  address, return 429 when exhausted, and do not queue excess requests.
- The native mobile client does not require CORS; browser access is not enabled
  until an explicit allowlist policy is defined.
- Provider credentials remain backend-only and are never part of mobile config.

## Future accounts
Before accounts are introduced, define deletion/export, retention, authentication lifecycle and migration of anonymous local data.
