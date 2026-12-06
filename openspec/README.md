# OpenSpec

Product and architecture changes should be specified before implementation.

Recommended lifecycle:

```text
proposal -> spec -> implementation -> test -> review -> PR
```

Each non-trivial change should state:
- problem and user value
- scope / non-goals
- acceptance criteria
- architecture/API impact
- test plan
- rollout or migration concerns

The OpenSpec CLI is pinned to `@fission-ai/openspec@1.7.0`; `openspec/config.yaml` selects the `spec-driven` schema. Run it with `npx -y @fission-ai/openspec@1.7.0 <command>`, for example `validate <change> --strict`. CI does not run it.
