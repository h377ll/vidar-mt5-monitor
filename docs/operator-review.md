# Keeping an Obsidian journal of protection changes

A request to move a stop and the confirmation that it moved can arrive minutes
apart. Recording each as a separate event keeps the journal accurate even when
a request is declined or the result is still unknown.

## Start a note

1. Copy the [blank note](../skills/obsidian-registro/assets/ficha.md) into a
   new Markdown note in Obsidian. Give it a local reference such as `OP-A`.
   Use a different reference for another position in the same instrument.
2. Follow the [Spanish instructions](../skills/obsidian-registro/SKILL.md) to
   fill the table. Give each event its own key and include the time zone when
   known. Leave unobserved values as `—`.
3. If an event appears twice with the same key and values, keep one row.
   If the values differ, keep the original and flag the discrepancy for review.

## Worked example

All values below are invented. The operator requests a stop change to the entry
price of 100. The target stays at 106.

| Key | Time (UTC) | Event | Observed stop | Observed target | Evidence |
|---|---|---|---|---|---|
| A1 | 09:00 | Position opened at 100 | 98 | 106 | Fill confirmation |
| A2 | 09:10 | Stop change to 100 requested | — | — | Operator request |
| A3 | 09:12 | Levels verified | 100 | 106 | Subsequent position read |

If the record ends at A2, the request remains unverified. If A3 arrives twice,
the table still contains three rows. Neither case establishes a close or a net
result. A partial exit leaves the position open while remaining volume is known.
A position missing from a later list needs separate closing evidence.

The skill uses only the facts supplied by the writer. It works without scripts,
vault access, broker credentials or a connection to a trading terminal.
This documentation update leaves the public monitor and its validation baseline
unchanged.
