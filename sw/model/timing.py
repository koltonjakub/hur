from collections import Counter
from time import perf_counter_ns


class Stopwatch:
    """Each lap() charges the time since the previous lap to the named stage."""

    def __init__(self):
        self.ns, self.laps = Counter(), Counter()
        self.last = perf_counter_ns()

    def lap(self, stage):
        now = perf_counter_ns()
        self.ns[stage] += now - self.last
        self.laps[stage] += 1
        self.last = now


class NoStopwatch:
    def lap(self, stage):
        pass


def lap_cost_ns(samples=100_000):
    watch = Stopwatch()
    for _ in range(samples):
        watch.lap("empty")
    return watch.ns["empty"] / samples


def profile(run, repeat):
    """Stage times in ns of the fastest of `repeat` runs, corrected for the cost of lap()."""
    best = None
    for _ in range(repeat):
        watch = Stopwatch()
        run(watch)
        if best is None or sum(watch.ns.values()) < sum(best.ns.values()):
            best = watch
    cost = lap_cost_ns()
    return {stage: max(ns - cost * best.laps[stage], 0) for stage, ns in best.ns.items()}
