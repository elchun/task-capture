from __future__ import annotations

import argparse
import sys

from .litereality import export_take
from .session import Session
from .validate import validate


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="taskcapture")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("info", help="summarise a session")
    p.add_argument("session")

    p = sub.add_parser("validate", help="check a session is complete and consistent")
    p.add_argument("session")
    p.add_argument("--skip-video", action="store_true", help="don't decode rgb.mp4 to count frames")

    p = sub.add_parser("to-litereality", help="write a take as a LiteReality scan folder")
    p.add_argument("session")
    p.add_argument("take", help="take id, e.g. take_001")
    p.add_argument("out")
    p.add_argument("--stride", type=int, default=1)

    args = parser.parse_args(argv)
    session = Session(args.session)

    if args.cmd == "info":
        print(f"session {session.id} ({session.stage})")
        for o in session.objects:
            print(f"  object {o.name}: {o.image_count} images, model={o.model}")
        print(f"  room: {session.room.usdz if session.room else 'missing'}")
        for t in session.takes:
            e = t.entry
            print(f"  {t.id}: {len(t)} frames, {e['duration']:.1f} s, "
                  f"{e['dropped_frames']} dropped — {t.description}")
        return 0

    if args.cmd == "validate":
        report = validate(session, decode_video=not args.skip_video)
        for w in report.warnings:
            print(f"warning: {w}")
        for e in report.errors:
            print(f"error: {e}")
        print("OK" if report.ok else "FAILED")
        return 0 if report.ok else 1

    if args.cmd == "to-litereality":
        n = export_take(session, args.take, args.out, stride=args.stride)
        print(f"wrote {n} frames to {args.out}")
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main())
