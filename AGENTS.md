# Monitor App Repository Instructions

These instructions apply to every person or agent changing this repository.

## Required preflight

Use a risk-based preflight. Do not reread unchanged documents already reviewed in the current task.

Always, before editing:

1. Read `docs/README.md`, `docs/ROADMAP.md` (the ordered 2.x queue) and `lite/README.md`. `TODO.md` is the old 1.x (.NET) list, kept only as history.
2. Inspect `git status --short --branch` and the relevant files for overlapping work.
3. Search `Monitor App Design Specification.txt` and `docs/DECISIONS.md` for the requirement or decision governing the task.
4. Read the relevant sections of `lite/FORMAT.md`, `lite/SECURITY.md` and `docs/SECURITY.md` based on the files and boundaries affected. `docs/ARCHITECTURE.md`, `docs/DEVELOPMENT.md`, `docs/TESTING.md` and `docs/RELEASES.md` describe the removed 1.x (.NET) app and are history.

Read the complete product specification and complete documentation set only when the change is product-wide, changes architecture or trust boundaries, changes platform/release claims, introduces a new domain model, or cannot be safely scoped by search. A narrow documentation correction may begin after the relevant sections and repository state are understood. No application code, configuration, schema, packaging, or test change may begin before its applicable preflight is complete.

Keep preflight output compact. Do not print entire documents merely to prove they were read; use targeted ranges and searches, and summarize conflicts or constraints that affect the work.

## Product authority

`Monitor App Design Specification.txt` is the product authority. Its labels have distinct force:

- `CONFIRMED USER DIRECTION` is a requirement.
- `ASSISTANT PROPOSAL` is a working suggestion, not an approved requirement.
- `OPEN EXPLORATION` remains unresolved.
- `REJECTED OR DEPRIORITIZED` must not return as a primary direction without explicit user approval.

Do not silently promote a proposal or open question into a confirmed decision. Record working technical decisions in `docs/DECISIONS.md`.

## Delivery priority

Functionality comes before visual polish. Build and validate the operational path in this order:

1. Shared domain contracts and executable build system.
2. Peer identity, bilateral pairing, local storage, and local query.
3. Direct reconnection, origin-owned history replication, and convergence.
4. Windows, Fedora, Ubuntu, and Android peer services within platform limits.
5. Observed-device adapters, explicit collector ownership, and LAN topology.
6. Cross-platform installation, recovery, and automated updates.
7. Historical reconstruction and meaningful functional clients.
8. Advanced visuals, animation, and final UI polish.

Temporary interfaces may be plain, but they must be usable, truthful, and accessible enough to test the functionality they expose.

## Supported targets

The requested device targets are Android, Windows, Fedora, and Ubuntu. A feature is not cross-platform merely because shared code compiles. Document and test platform-specific behavior. Do not claim support for an operating system that has not passed its required test level in `docs/TESTING.md`.

## Implementation rules

- Treat Tailscale as user-managed reachability only; Monitor App identity must not trust an IP address or tailnet membership alone.
- Build equal peers, not a controller/agent topology. Bind listeners only to deliberately configured private interfaces; never expose public monitoring ports by default.
- Preserve origin ownership and idempotent per-origin replication; no global consensus is required for origin-owned streams.
- Keep adapter credentials local, collector ownership explicit, and observed-device identity independent of the current collection host.
- Enforce the aggregate-without-communication-identities network-data boundary and the separate opt-in boundary for defensive security modules.
- Treat read-only telemetry and operational actions as different permission domains.
- Preserve timestamps, source, unit, freshness, and quality with collected data.
- Keep the visual scene a projection of the domain model, never the source of truth.
- Avoid speculative frameworks and abstractions that do not serve a current todo item or recorded decision.
- Do not add advanced visual work while a prerequisite functional path in `docs/ROADMAP.md` is incomplete unless the user explicitly reprioritizes it.

## Test contract

Tests must execute and must protect behavior important to the app's operation. Tests live next to the code: `dart test` in `lite/core`, `flutter test` in `lite/app`; CI (`.github/workflows/lite.yml`) is the gate.

At minimum:

- Run the relevant tests before declaring work complete.
- Test real production code paths, not a duplicate implementation in the test.
- Do not use tautological assertions, unconditional passes, or mocks of the exact behavior under test.
- Integration tests must use the real protocol, persistence adapter, or process boundary named by the test.
- Every fixed defect needs a regression test when the behavior can be tested deterministically.
- If a required test cannot run in the current environment, report it as unverified. Do not describe it as passing.

For documentation-only changes that do not alter commands, contracts, configuration, packaging, or executable behavior, `git diff --check` plus targeted link/consistency checks is sufficient. Do not run the full build and test suite by default. Run broader verification only when the documentation changes executable instructions or when requested.

Read-only review, diagnosis, status reporting, or any task that leaves no tracked repository diff requires no build, test, or verification command.

## Documentation and todo contract

Every change must leave the documentation set accurate.

- Update the row's status in `docs/ROADMAP.md` when starting, completing, splitting, or discovering work.
- Update `docs/CHANGELOG.md` with user-visible or operational changes.
- Update `lite/FORMAT.md` when a file in the shared folder changes shape, and `lite/README.md` when what runs or how it is set up changes.
- Update `docs/SECURITY.md` when trust boundaries, credentials, permissions, or data collection change.
- Update `docs/DECISIONS.md` for any decision that constrains future implementation.
- Keep completed todo history concise; durable history belongs in the change log and decision log.

## Multi-agent collaboration (Claude and ChatGPT)

Two AI agents, Claude and ChatGPT, work on this repository in parallel. Before any change, read [`docs/COLLABORATION.md`](docs/COLLABORATION.md), the shared work board, and follow it. For Monitor App 2.x (`lite/`), [`docs/ROADMAP.md`](docs/ROADMAP.md) is the ordered backend queue, and its section 3 is the standing order for long working sessions.

- Read the required documents it lists (`docs/VISION.md`, `docs/SCENARIOS.md`, `docs/ARCHITECTURE-MODEL.md`) and follow its core principles.
- There are no ownership areas. Take the next free task from its single ordered queue, claim it there, and work on your own branch (`claude/...` or `chatgpt/<task-id>-<topic>`) with a pull request. Never push to `main`, and never force-push, rebase, or commit to the other agent's branch.
- Push work in progress often, keep a handoff note at the top of the PR description, and treat claims with no push for 24 hours as expired.
- Shared model, security and sync changes need review by the other agent or Wilson before merge.
- Edit shared logs (`docs/ROADMAP.md`, `docs/CHANGELOG.md`, `docs/DECISIONS.md`) only for your own task, append-only. Write any `.proto` field or schema version bump in your claim first.

## Delegation within one agent


The primary coordinator should delegate only substantial, clearly separable implementation or test work when requested by the user. Do not create subagents for preflight, small documentation edits, or work that the coordinator can complete directly at lower coordination cost. Each delegated agent uses the same risk-based preflight, works within an explicit scope, and reports files changed and tests run. Agents share the same working tree, so avoid overlapping edits and preserve unrelated work.

Keep progress communication proportional: one update at the start, at a meaningful blocker or scope change, and before a long-running verification step. Prefer one bounded wait over repeated polling and do not stream routine command output unless it changes the result.

## Completion report

Every completed task report must state:

- What changed.
- Which tests actually ran and their results.
- Which platform behavior was verified.
- Which documentation and todo entries were updated.
- Any unverified assumption, deferred task, or new risk.
