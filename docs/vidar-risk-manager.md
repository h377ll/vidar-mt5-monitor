# VidarRiskManager 1.02 · Public demo

[EA source](../ea/VidarRiskManager.mq5) · [Local helper](../tools/vrm_demo.py) · [Offline tests](#offline-tests)

The manager keeps a local journal and can submit **SL/TP modifications** to MT5
for existing demo positions and eligible pending orders. Management is off by
default. Each proposal requires a review and a second click on the chart.
The observer, offline simulator and Obsidian template remain independent.

![Idle demo panel and pixel tree](vidar-risk-manager.svg)

*Illustration with invented data, drawn from the EA's pixel pattern. The tree
only appears in the idle panel when there is enough room. It has no trading
function.*

## Start in read-only mode

1. Use a separate, connected MT5 demo terminal. Open its data folder and copy
   `ea/VidarRiskManager.mq5` into `MQL5/Experts`. Compile it in MetaEditor.
2. Attach one instance to a spare chart. Keep algorithmic trading disabled for
   this check. Enter the exact demo login in `CUENTA` and the exact server name
   in `SERVIDOR`. No password is needed by the EA. Avoid sharing inputs,
   presets or screenshots. Leave `GestionDemo=false`.
3. Check the **DEMO** heading and the **Diario** line. `DiasDiario` sets the
   history window on startup and reconnection, including the current server day.
   Its default is 7 and its range is 1–31. A single chart can monitor multiple
   symbols. Keep the symbols available in Market Watch.
4. To check the local mailbox with Python 3.10+, set `FILES` to the resolved
   absolute path of this terminal's `MQL5/Files` folder. Run from the repository
   root. The helper uses ordinary files on a local filesystem with hard links.

```sh
FILES="/path/to/demo/MQL5/Files"
python3 -I -B tools/vrm_demo.py --files "$FILES" ping
```

`PONG` means the file exchange and in-memory checks passed. It gives no
assurance about server acceptance of a modification. The EA rejects a different
login or server, non-demo modes, the Strategy Tester and optimization. Server
names are limited to 60 ASCII characters using letters, digits, spaces and
`._-+#()`. The helper requires one connected demo session and a state stamp
no older than 30 seconds.

## Preview a change

These examples use a fictional symbol and ticket. They only request a preview.

```sh
python3 -I -B tools/vrm_demo.py --files "$FILES" be TEST 105
python3 -I -B tools/vrm_demo.py --files "$FILES" levels P 123 TEST --sl 101 --when BID_GE --threshold 105
```

- `be` requires exactly one position on the exact symbol. It looks up the ticket
  and entry in MT5, retains TP and refuses an already reached trigger. A buy
  uses Bid ≥ trigger, a sell uses Ask ≤ trigger. Break-even here means the entry
  price. Costs, spread and slippage may leave a nonzero result.
- `levels` addresses a position (`P`) or an existing, unfilled pending order
  (`O`) by ticket and symbol. Omit a level to preserve it. Zero cannot remove
  protection. An explicit SL can widen risk, so review both old and new levels.
  Conditions are `BID_GE`, `BID_LE`, `ASK_GE`, `ASK_LE` or `NOW` (default).
  The EA checks market constraints again before an attempt. A future-level
  preview cannot guarantee acceptance when the trigger is reached.

## Optional management on demo

Set `GestionDemo=true` only in a dedicated demo environment where the terminal,
EA and account permit algorithmic trading. Check other attached programs before
enabling the terminal-wide permission. Append `--propose` to a preview command
to request an on-chart review. This creates a fresh request and cannot click
the chart. The helper prints local identifiers and prices. Keep its output private.

1. Check account, symbol, ticket, trigger, current SL/TP and replacements.
   Choose **Revisar niveles** and review the exact values again.
2. **SI, CAMBIAR AHORA** requests an immediate change after confirmation.
   **SI, ARMAR UNA VEZ** authorizes one future attempt. **Descartar** rejects a
   proposal. **Desarmar** cancels an armed rule before it triggers.
3. Check the final receipt and MT5. `AWAITING_OPERATOR` and `ARMED` are waiting
   states. `VERIFIED` means MT5 returned the target levels during read-back.
   For `NOT_CONFIRMED`, a timeout or an interrupted attempt, reconcile in MT5
   before considering any new proposal. Never automatically resubmit.

At most 16 plans can coexist, one per target. Orders retain their original
entry attributes. The only possible trade actions are `TRADE_ACTION_SLTP` and
`TRADE_ACTION_MODIFY`. There is no entry, close, cancellation of a broker order
or volume change. Clearing a *plan* only affects the local instruction.

An armed condition has no timer-based expiry. The terminal must be running and
connected, with recent quotes. Checks use observed prices and can miss a crossing
during downtime. A condition already satisfied on reconnection can trigger then.
Previously approved conditional plans can be restored from local files and MT5
global variables. **Disarm before disabling management or removing the EA** if
you want to revoke a rule. Read-only mode leaves saved plans on disk. A changed
target invalidates the plan. A reserved attempt is never automatically retried.

## Journal and privacy

Everything is under the terminal's local `MQL5/Files` directory with prefix
`VRM_Demo102_<login>_<server>_`. Treat the directory and MT5 profile as trusted
and private. Nothing here authenticates other software running as the same user.
Keep them out of source control, shared folders and public backups.

| Suffix | Contents |
|---|---|
| `diario.jsonl` | Exposure, health, history and stop events. History includes deals, commissions, swap, fees, orders and open positions. |
| `state.txt`, `lock` | Session, connection and permission flags, single-instance lock. |
| `request.txt`, `.used`, `.be_checked` | Request and consumption evidence. A busy mailbox is never overwritten by the helper. |
| `.plan`, `.spent`, `.reply` | Proposal, consumed plan and latest result for an ID. |

Daily history snapshots can repeat. Reconcile by account, server and deal or order
ticket. Summing repeated snapshots double counts results. A day with more than
260 combined historical orders and deals, a payload over 132,000 characters, or
an unstable read can leave history incomplete. Check the Experts log. History
expects a three-character account currency. Plan for local file growth and
retention. The EA does not sync to a vault, upload records or set up a service.
For manual notes see [the Obsidian example](operator-review.md).

## Offline tests

```sh
python3 -I -B tests/run_risk_manager.py
python3 -I -B tests/run_demo_mailbox.py
```

The first harness uses Python and a C++17 compiler to test extracted logic with
synthetic MT5 functions. The second uses a temporary mailbox and fake replies.
The public EA was also compiled in MetaEditor with zero errors and warnings.
No broker transaction, chart interaction or live deployment was used for this
release check. The project makes no claim of endorsement or trading-firm approval.
