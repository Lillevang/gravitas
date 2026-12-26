"""The stages of the race and which simulation steps its frames need.

Rates are steps per second at 100,000 bodies in a random cloud, measured on
2026-12-25 on mains power (BENCHMARK.md, section 27).

- Direct summation: 2 steps on 1 thread and 6 steps on 24 threads.
- "Barnes-Hut, 24 threads" is the first parallel version, as recorded in
  BENCHMARK.md section 15 in November. It was not measured again.
- The stages from the flat tree on are 24 workers, 100 steps: the median of
  three runs, and the mean of three for the last one.

"Tuned leaf size" (16.78 steps/s, between the first Barnes-Hut and the flat
tree) is left out to keep the grid at nine panels.
"""

FPS = 30
SECONDS = 12
FRAMES = FPS * SECONDS

STAGES = [
    ("Direct sum, 1 thread", 0.038),
    ("Direct sum, 24 threads", 0.29),
    ("Barnes-Hut, 24 threads", 10.69),
    ("Flat tree", 21.14),
    ("Tree-order traversal", 27.19),
    ("Packed bodies, iterative walk", 45.81),
    ("Leaf opening test, vector loop", 74.75),
    ("One tree walk per leaf", 122.91),
    ("32-bit factor, fewer wake-ups", 139.9),
]


def step_at(rate, frame):
    return int(rate * frame / FPS)


def needed_steps():
    steps = set()
    for _, rate in STAGES:
        for frame in range(FRAMES):
            steps.add(step_at(rate, frame))
    return sorted(steps)


if __name__ == "__main__":
    print("\n".join(str(step) for step in needed_steps()))
