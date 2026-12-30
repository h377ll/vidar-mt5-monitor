"""Local MT5 demo mailbox. Preview or propose a change. Only the EA can accept it."""
import argparse
import os
from pathlib import Path
import re
import secrets
import stat
import tempfile
import time


def require(ok, message):
    if not ok:
        raise ValueError(message)


def read(path):
    info = path.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_size <= 1024, "Invalid mailbox file")
    with path.open("rb") as stream:
        raw = stream.read(1025)
    require(0 < len(raw) <= 1024 and all(32 <= c <= 126 for c in raw), "Invalid mailbox data")
    return raw.decode("ascii").split("|")


def session(directory):
    require(directory.is_absolute() and directory.resolve(strict=True) == directory
            and directory.is_dir() and directory.name == "Files" and directory.parent.name == "MQL5",
            "Use the absolute, resolved path of this demo terminal's MQL5/Files")
    ready = []
    for path in directory.glob("VRM_Demo102_*_state.txt"):
        row = read(path)
        require(len(row) == 12 and row[0] == "VRM1" and row[2].isdecimal(), "Invalid state")
        if row[5] != "READY" or row[6] != "1" or not 0 <= time.time() - int(row[2]) <= 30:
            continue
        require(re.fullmatch(r"[0-9]+-[0-9]+-[0-9]+", row[1])
                and re.fullmatch(r"[1-9][0-9]{0,18}", row[3])
                and re.fullmatch(r"[a-zA-Z0-9._+#() -]{1,60}", row[4])
                and all(v in ("0", "1") for v in row[6:]), "Invalid identity or permissions")
        prefix = f"VRM_Demo102_{row[3]}_{row[4]}_"
        require(path.name == prefix + "state.txt", "Identity mismatch")
        ready.append((prefix, row[1], row[3], row[4], row[6:]))
    require(len(ready) == 1, "Exactly one connected demo session required")
    return ready[0]


def exchange(directory, identity, fields):
    prefix, sid, login, server, flags = identity
    require(session(directory) == identity, "Session or permissions changed")
    if fields[0] in ("PROPOSE", "BE_PROPOSE"):
        require(all(flag == "1" for flag in flags), "Check demo permissions and GestionDemo")
    request_id = secrets.token_hex(12)
    target = directory / (prefix + "request.txt")
    reply = directory / (prefix + request_id + ".reply")
    require(not os.path.lexists(reply), "Unexpected existing receipt")
    body = "|".join(["VRM1", sid, request_id, login, server, *fields]).encode("ascii")
    require(len(body) <= 1024, "Request too long")
    tmp = tempfile.NamedTemporaryFile(dir=directory, prefix=prefix, delete=False)
    name = tmp.name
    try:
        with tmp:
            tmp.write(body)
            tmp.flush()
            os.fsync(tmp.fileno())
        # Publish one complete file without replacing an occupied mailbox.
        os.link(name, target)
    finally:
        os.unlink(name)
    print("Request", request_id)
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        if os.path.lexists(reply):
            data = read(reply)
            require(len(data) >= 5 and data[:2] == ["VRM1", request_id]
                    and re.fullmatch("[A-Z0-9_]+", data[2]) and data[3].isdecimal(),
                    "Invalid receipt. Inspect the chart")
            print(data[2])
            return data
        time.sleep(0.1)
    raise ValueError("No receipt yet. Inspect the chart and .reply file before trying again")


def valid_price(price):
    return bool(re.fullmatch(r"(?:0|[1-9][0-9]{0,9})(?:\.[0-9]{1,10})?", price)
                and 0 < float(price) < 1e10)


def run(args):
    directory = args.files
    identity = session(directory)
    if args.command == "ping":
        result = exchange(directory, identity, ["PING", "P", "-", "-", "-", "-", "NOW", "-"])
        require(result[2] == "PONG", "Self-test failed")
        return
    require(re.fullmatch(r"[A-Za-z0-9_.#+-]{1,40}", args.symbol), "Invalid exact symbol")
    if args.command == "be":
        require(valid_price(args.threshold), "Expected a positive decimal trigger")
        view = exchange(directory, identity, ["BE_REVIEW", "P", "-", args.symbol,
                                              "-", "-", "AUTO", args.threshold])
        require(len(view) == 12 and view[2] == "BE_PREVIEW"
                and re.fullmatch("[1-9][0-9]{0,17}", view[4]) and view[5] == args.symbol
                and view[6] in ("BID_GE", "ASK_LE") and view[7] == args.threshold
                and valid_price(view[8]), "No valid break-even preview")
        print(f"{view[5]} #{view[4]} | {view[6]} {view[7]} | SL {view[9]} -> {view[8]} | TP unchanged {view[10]}")
        if not args.propose:
            return
        fields = ["BE_PROPOSE", "P", view[4], view[5], view[8], "-", view[6], view[7], view[1]]
    else:
        require(re.fullmatch("[1-9][0-9]{0,17}", args.ticket), "Invalid ticket")
        require((args.sl != "-" or args.tp != "-")
                and all(v == "-" or valid_price(v) for v in (args.sl, args.tp)),
                "Choose a positive SL or TP. Omitted levels stay unchanged")
        require((args.when == "NOW" and args.threshold == "-")
                or (args.when != "NOW" and valid_price(args.threshold)), "Check condition and trigger")
        fields = ["PROPOSE" if args.propose else "REVIEW", args.kind, args.ticket,
                  args.symbol, args.sl, args.tp, args.when, args.threshold]
    result = exchange(directory, identity, fields)
    if not args.propose:
        require(result[2] == "PREVIEW" and len(result) == 8, "No valid preview")
        print(f"SL {result[4]} -> {result[6]} | TP {result[5]} -> {result[7]}")
    else:
        require(result[2] == "AWAITING_OPERATOR", "Check the chart and receipt")
        print("Review the exact ticket, condition and levels on the demo chart. No change authorized here.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--files", type=Path, required=True)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("ping", help="Run the EA's in-memory self-test")
    be = commands.add_parser("be", help="Preview break-even on one unique position")
    be.add_argument("symbol")
    be.add_argument("threshold")
    levels = commands.add_parser("levels", help="Preview SL/TP on an existing position (P) or pending order (O)")
    levels.add_argument("kind", choices=("P", "O"))
    levels.add_argument("ticket")
    levels.add_argument("symbol")
    levels.add_argument("--sl", default="-")
    levels.add_argument("--tp", default="-")
    levels.add_argument("--when", choices=("NOW", "BID_GE", "BID_LE", "ASK_GE", "ASK_LE"), default="NOW")
    levels.add_argument("--threshold", default="-")
    for command in (be, levels):
        command.add_argument("--propose", action="store_true", help="Ask for review in MT5")
    args = parser.parse_args()
    try:
        run(args)
    except FileExistsError:
        parser.exit(1, "Mailbox busy. Inspect the existing request first.\n")
    except OSError as exc:
        parser.exit(1, f"Local file error ({exc.errno}). Inspect the terminal and permissions.\n")
    except ValueError as exc:
        parser.exit(1, f"{exc}\n")


if __name__ == "__main__":
    main()
