# Coding rules

Use AGENTS.md for workflow and operational-rules.md for decisions.

## File size

1. **Keep files within 500 lines.** Extract focused modules early. Never raise the limit.

## Structure

2. **Reuse existing helpers.** Keep each piece of logic in one place.
3. **Search before adding a file.** Explain in the commit or PR why an existing module could not take the change.
4. **Keep async work responsive.** Move blocking I/O to workers and CPU-heavy work to separate processes. Await or explicitly handle every task.

## Pattern files

Hook and CI deny patterns live in `.forbidden-patterns/*.txt`, including secrets.txt.

## Communication

5. **Cite file:line** and explain the consequence of each finding.

## Testing

6. **Prove the behavior.** Record lint/format, type, unit/integration and property-test tools in AGENTS.md. Cover edge cases. Watch a regression test fail before the fix and pass afterward. Explain any test that already passes on the base. Assert the intended result. Use a real isolated test database and production-equivalent provisioning for staging.
7. **Keep hooks active.** Enforce size, patterns, secrets and lint at commit. Require type checks in CI even when local checks only warn.

## Observability

8. **Log structured JSON** with fields passed separately. Exclude secrets.
9. **Use stable snake_case events** such as request_received.
10. **Trace requests across services.** Propagate, log and return a correlation ID. Generate missing IDs. Prefer traceparent, then X-Request-Id.

## Versioning

11. **Keep interfaces compatible.** Before renaming, removing or changing a type, bump the schema version, notify consumers and allow a transition where feasible.

## Dependencies

12. **Verify packages before adding them.** Prefer existing dependencies, then the standard library. Check registry name, scope, source, releases and downloads for lookalikes before editing manifests or locks. Record the choice and evidence in the commit or PR.

## Data and failure handling

13. **Validate every boundary.** Test actual fields and types even with typed inputs.
14. **Read the schema before writes.** Check models, enums and constraints before queries or migrations.
15. **Surface failures.** Log the reason at WARN or higher without sensitive data. Return an explicit error or partial result.

## Project-specific additions

Record local constraints and the reason for each.
