"""Run the R4 Earth, surface and interior scenario on three ENet authorities."""

import argparse
import subprocess

from RUN_PLANET_CLUSTER import run, ENGINE


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--bots", type=int, choices=(10, 50, 100), nargs="+")
    cli.add_argument(
        "--items", type=int, default=100, help="individual items per player (4..500)"
    )
    cli.add_argument(
        "--turns", type=int, choices=range(3, 19), default=3, help="bot legs per player"
    )
    modes = cli.add_mutually_exclusive_group()
    modes.add_argument(
        "--fault",
        action="store_true",
        help="verify fail-closed behaviour when C exits during transfer",
    )
    modes.add_argument(
        "--retire", action="store_true", help="retire C with both players inside"
    )
    modes.add_argument(
        "--elastic", action="store_true", help="delegate the room based on occupancy"
    )
    display = cli.add_mutually_exclusive_group()
    display.add_argument("--graphics", action="store_true")
    display.add_argument("--headless", action="store_true")
    args = cli.parse_args()
    if args.fault and (args.graphics or args.bots):
        cli.error("the room fault test runs headless with two players")
    if args.bots and (args.elastic or args.graphics or args.retire):
        cli.error("graphics and elastic mode require the two-player walk")
    if not 4 <= args.items <= 500:
        cli.error("use 4 to 500 items per player")
    if (
        subprocess.check_output([ENGINE, "--version"], text=True).strip()
        != "4.7.1.stable.double.custom_build.a13da4feb"
    ):
        raise RuntimeError("unexpected Godot build")
    for count in args.bots or [2]:
        run(
            count,
            not args.bots,
            args.graphics,
            items=args.items,
            elastic=args.elastic,
            retire=args.retire,
            turns=args.turns,
            fault=args.fault,
        )


if __name__ == "__main__":
    main()
