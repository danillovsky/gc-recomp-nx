#!/usr/bin/env python3
"""Writes a random but reproducible GCRT_INPUT script for automated GAZE69 play tests.

The script boots into New Game (title at ~50 s, then three A presses), then plays: it walks
in random directions, taps A, B, X and Y, holds L or Z now and then, and opens the pause
menu and resumes, so that long runs reach many situations. The same seed gives the same script.

Usage: python3 -I tools/playtest_input.py [--seed N] [--seconds S] [--load] > script.txt
The output is one line for GCRT_INPUT (headless runner) or --input (frontend).
"""
import argparse
import random

BOOT = [(50.0, "start"), (50.3, "-"), (62.0, "a"), (62.3, "-"), (74.0, "a"), (74.3, "-"), (86.0, "a"), (86.3, "-")]
# --load: no press until the main menu is up whether or not the intro film plays (80 s at the
# latest), then Load Game and the first save. Play starts at 125 s.
LOAD = [(90.0, "sdown"), (90.3, "-"), (93.0, "a"), (93.3, "-"), (101.0, "a"), (101.3, "-")]
DIRECTIONS = ["sup", "sdown", "sleft", "sright", "sup+sleft", "sup+sright", "sdown+sleft", "sdown+sright", "-"]
TAPS = ["a", "a", "a", "b", "x", "y"]


def script(seed: int, seconds: float, load: bool = False) -> str:
    rng = random.Random(seed)
    events = list(LOAD if load else BOOT)
    t = 125.0 if load else 95.0
    while t < seconds:
        move = rng.choice(DIRECTIONS)
        hold = ""
        if rng.random() < 0.08:
            hold = rng.choice(["l", "z", "r"])
        held = "+".join(x for x in (move, hold) if x and x != "-") or "-"
        length = rng.uniform(0.4, 3.0)
        end = min(t + length, seconds)
        events.append((t, held))
        # Taps while moving: press for 0.15 s, then back to the held input.
        tap_at = t + rng.uniform(0.1, 0.6)
        while tap_at + 0.3 < end:
            if rng.random() < 0.5:
                tap = rng.choice(TAPS)
                events.append((tap_at, tap if held == "-" else held + "+" + tap))
                events.append((tap_at + 0.15, held))
            tap_at += rng.uniform(0.3, 1.2)
        t = end
        # Now and then open the pause menu and leave it with A on Resume Game, its first item.
        if rng.random() < 0.03 and t + 2.5 < seconds:
            events += [(t, "start"), (t + 0.2, "-"), (t + 1.5, "a"), (t + 1.7, "-")]
            t += 2.5
    events.sort(key=lambda e: e[0])
    return ",".join(f"{at:.2f}:{buttons}" for at, buttons in events)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--seconds", type=float, default=600.0)
    parser.add_argument("--load", action="store_true", help="load the first save instead of starting a new game")
    args = parser.parse_args()
    print(script(args.seed, args.seconds, args.load))


if __name__ == "__main__":
    main()
