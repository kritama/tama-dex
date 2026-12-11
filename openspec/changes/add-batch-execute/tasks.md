# Tasks

## 1. Library

- [ ] 1.1 Extend `@execute_input` and the execute output schema with the batch form. Verification: tests that the single form is unchanged and the batch form validates, including 33 steps.
- [ ] 1.2 Add `Tama.Dex.execute_batch/4` with validation before dispatch, `batch_refused`, `batch_too_large` and `mixed_sources`. Verification: tests that no executor is called on any refusal.
- [ ] 1.3 Add the optional `execute_batch/2` callback and the sequential fallback with step outcomes. Verification: tests for stop, continue, a raising executor, a short batch reply and invalid results, and that nothing is retried.
- [ ] 1.4 Accept the batch form in `Tama.Dex.MCP.handle_execute/4`. Verification: MCP handler tests for both forms.
- [ ] 1.5 Add the `[:tama_dex, :execute_batch]` span. Verification: a test that metadata holds counts only.

## 2. Release checks

- [ ] 2.1 Run `mise run check`, Dialyzer and `mix docs`. Verification: all pass.
