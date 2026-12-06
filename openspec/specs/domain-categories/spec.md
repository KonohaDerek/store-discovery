# domain-categories Specification

## Purpose
TBD - created by archiving change domain-v1-add-food-bar. Update Purpose after archive.
## Requirements
### Requirement: Documented v1 categories include every emitted category
The "Normalized categories — v1" list in `docs/domain.md` SHALL include every
category the intent parser can emit, including `food.bar`.

#### Scenario: Parser emits food.bar
- **WHEN** the intent parser returns `food.bar` for a request
- **THEN** `food.bar` appears exactly once in the documented v1 category list

