# Roadmap history — Phase 397

## Phase 397 — Client strings are throttled and parsed safely

Log lines that carry client strings are unthrottled, and `int()`/`float()` on non-numbers raise SCRIPT ERRORs. Review of 2026-12-22, issues #971.

**Done (2026-12-22).** `ClientInput` (`src/networking/client_input.gd`) checks every client packet once, before any handler: a number, flag or table field of the wrong type refuses the packet. A client's text and the refusals a client can cause are logged only through `ClientInput.warn`: 32 characters, one line, no control characters, and at most 5 lines of a kind per 10 s whoever sends them, with the rest counted on the next line. The suite sends every client packet type junk in every field the router reads, and floods the log helper.

- Client strings in logs are truncated and rate-limited; numeric fields are validated (`is_valid_int`/`is_valid_float`) before conversion.

**Acceptance criteria**
- Suite: a flood of junk strings writes a bounded number of log lines; non-numeric fields are refused with no SCRIPT ERROR.
