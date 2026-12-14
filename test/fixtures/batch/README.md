# Shared execute examples

[Macus #87](https://github.com/upmaru/macus/pull/87) and
[ExOS #13](https://github.com/upmaru/exos/pull/13) can use
[execute.json](execute.json) to test the gateway's MCP output. The file
contains one request and five alternative responses. The digest is a
synthetic example. Each host must verify its own signed plan.

The gateway maps stable step IDs `s1` and `s2` to one-based indices 1 and 2.
The interrupted response assumes explicit evidence that step 2 never ran.
Without that proof, both entries would be unknown. Resolve a pending
execution by status using `ex_42` and retain that identity in the final
response. Never issue a second submission for recovery.
