# Benchmarks

An ongoing record of performance experiments in Gravitas.

The goal is to see how far we can push an N-body simulation through parallelism, better algorithms and eventually lower-level optimisation.

## Test environment

- CPU: AMD Ryzen AI 9 HX 370
- 4 Zen 5 cores (up to 5.16 GHz)
- 8 Zen 5c cores (up to 3.29 GHz)
- 12 physical cores, 24 threads
- OS: Fedora Linux
- Crystal: 1.22.3
- LLVM: 22.1.8

All benchmarks are compiled with `--release` and run without the HTTP server or browser rendering.

```sh
crystal build src/gravitas.cr --release -o bin/gravitas
```

## 1. Sequential direct calculation

The initial implementation calculates the gravitational acceleration of every body against every other body.

Time complexity: O(n²).

| Bodies | Steps | Elapsed | Steps/s |
|---:|---:|---:|---:|
| 1,000 | 100 | 0.440s | 227.18 |
| 5,000 | 100 | 6.023s | 16.60 |
| 10,000 | 100 | 24.014s | 4.16 |

The quadratic scaling becomes apparent at fairly modest body counts. At 10,000 bodies, each timestep requires almost 100 million gravitational interaction evaluations.

## 2. Parallel execution contexts

The force calculation is split into equally sized chunks, each executed in a fiber belonging to a parallel execution context.

All fibers read the same bodies array and return their calculated accelerations through a channel. The simulation waits for all chunks before proceeding.

```crystal
Fiber::ExecutionContext::Parallel.new(
  "physics",
  maximum: workers
)
```

### Initial results

| Workers | 1,000 bodies | 5,000 bodies | 10,000 bodies |
|---:|---:|---:|---:|
| 1 | 227.18 | 16.60 | 4.16 |
| 2 | 214.40 | 19.54 | 5.10 |
| 4 | 225.62 | 18.95 | 5.94 |
| 8 | 282.67 | 20.39 | 6.83 |
| 16 | 397.51 | 25.60 | 6.72 |

All values are timesteps per second.

The results were disappointing. With 10,000 bodies, eight workers only achieved a 1.64x speedup over sequential execution.

Given how little communication is required between workers, this was considerably worse than expected.

## 3. Explicit scheduler scaling

Setting the maximum number of schedulers in a parallel execution context does not guarantee that all of them are immediately active.

Adding the following after spawning the fibers made a substantial difference:

```crystal
@context.scale_up(workers)
```

### Results

| Workers | 1,000 bodies | 5,000 bodies | 10,000 bodies |
|---:|---:|---:|---:|
| 1 | 221.87 | 16.26 | 4.17 |
| 2 | 409.35 | 32.95 | 8.29 |
| 4 | 669.66 | 58.21 | 15.32 |
| 8 | 917.68 | 48.83 | 13.69 |
| 16 | 1,070.11 | 70.95 | 24.47 |

All values are timesteps per second.

At 10,000 bodies, two workers now achieved almost perfect scaling, with four workers reaching a 3.67x speedup.

The best result improved from 6.83 to 24.47 steps/s without changing the force calculation itself.

The lesson here is that scheduler behaviour matters, particularly when repeatedly submitting finite batches of CPU-intensive work.

## 4. CPU topology and power management

The HX 370 has two types of CPU cores with different clock speeds.

| Core type | Physical cores | Linux CPU IDs | Max frequency |
|---|---:|---:|---:|
| Zen 5 | 4 | 0-3, 12-15 | 5.16 GHz |
| Zen 5c | 8 | 4-11, 16-23 | 3.29 GHz |

The two core groups also have separate L3 cache domains.

The earlier benchmarks were run with Fedora's `balanced-battery` TuneD profile. Subsequent experiments were conducted after investigating the system's power settings. During the later regression investigation, the active profile was `throughput-performance`.

### Scaling across worker counts

10,000 bodies, 100 timesteps, three runs per configuration.

| Workers | Run 1 (s) | Run 2 (s) | Run 3 (s) | Mean steps/s | Speedup |
|---:|---:|---:|---:|---:|---:|
| 1 | 24.162 | 23.898 | 23.882 | 4.17 | 1.00x |
| 2 | 12.030 | 12.030 | 12.075 | 8.30 | 1.99x |
| 4 | 6.541 | 6.581 | 6.642 | 15.18 | 3.64x |
| 6 | 6.708 | 6.675 | 6.700 | 14.94 | 3.58x |
| 8 | 4.988 | 5.144 | 5.217 | 19.55 | 4.69x |
| 10 | 4.366 | 4.586 | 4.401 | 22.48 | 5.39x |
| 12 | 3.909 | 3.908 | 3.740 | 25.97 | 6.23x |
| 16 | 3.974 | 3.944 | 4.313 | 24.57 | 5.89x |
| 20 | 4.301 | 3.945 | 3.971 | 24.59 | 5.90x |
| 24 | 3.595 | 3.552 | 3.529 | 28.10 | 6.74x |

Scaling from one to four workers is nearly linear. Interestingly, six workers perform slightly worse than four.

One possible explanation is the heterogeneous CPU architecture. Equally sized chunks are not necessarily equally expensive in terms of execution time when running on cores with different computational capacities.

Since each timestep waits for every chunk to complete, faster cores may sit idle while slower cores finish their work.

CPU affinity was not controlled in these measurements, so this remains a hypothesis.

## 5. Workload granularity

Rather than assigning exactly one chunk to each scheduler, the number of chunks is made independently configurable.

For example, 12 schedulers with 16 chunks per worker gives us 192 independently scheduled fibers per timestep.

The intention is to give the scheduler more opportunities to distribute work across available cores, at the cost of additional scheduling, allocations and channel operations.

### Results

10,000 bodies, 100 timesteps.

All values are timesteps per second.

| Workers | 1 chunk | 2 chunks | 4 chunks | 8 chunks | 16 chunks |
|---:|---:|---:|---:|---:|---:|
| 4 | **15.57** | 15.21 | 15.01 | 14.40 | 14.89 |
| 6 | 14.98 | 15.35 | 17.38 | **18.84** | 18.42 |
| 12 | 25.64 | 27.26 | 28.57 | 29.16 | **30.30** |
| 24 | 28.10 | 28.40 | 28.63 | 29.56 | **29.96** |

Additional chunks provided the following improvements over static partitioning:

| Workers | Improvement |
|---:|---:|
| 4 | 0% |
| 6 | 25.8% |
| 12 | 18.2% |
| 24 | 6.6% |

With four workers, additional chunks introduce overhead without improving throughput.

With six and twelve workers, smaller chunks provide a noticeable improvement. This supports the hypothesis that static partitioning introduces load imbalance on heterogeneous hardware.

The fastest observed configuration is 12 workers with 16 chunks per worker.

These measurements are individual runs. The small difference between the best 12-worker and 24-worker configurations should not be considered conclusive.

## 6. Direct calculation results

10,000 bodies, direct gravitational force calculation.

| Implementation | Steps/s | Relative speedup |
|---|---:|---:|
| Sequential | 4.17 | 1.00x |
| Parallel, automatic scaling | 6.83 | 1.64x |
| Parallel, explicit scaling | 28.10 | 6.74x |
| Parallel, smaller chunks | 30.30 | 7.27x |

The fastest configuration performs approximately 3.03 billion gravitational interaction evaluations per second.

Power settings were not held constant throughout all experiments, so the table represents the optimisation journey rather than a strictly controlled comparison.

## 7. Interactive simulation with direct calculation

```sh
BODIES=10000 WORKERS=12 CHUNKS=16 STEPS_PER_FRAME=1 \
  ./bin/gravitas serve --galaxy
```

In practice, 10,000 bodies remain reasonably responsive in the browser. At 20,000 bodies, the simulation becomes noticeably sluggish.

The direct algorithm's quadratic complexity is becoming the limiting factor.

Based on the best measured throughput:

| Bodies | Estimated time per step | Estimated steps/s |
|---:|---:|---:|
| 10,000 | 33ms | 30.30 |
| 20,000 | 132ms | 7.58 |
| 50,000 | 825ms | 1.21 |
| 100,000 | 3,300ms | 0.30 |
| 1,000,000 | 330,000ms | 0.003 |

Only the 10,000-body result is measured. The remaining values are extrapolated assuming quadratic scaling and constant interaction throughput.

Rendering, HTTP and JSON serialisation are excluded.

## 8. Barnes-Hut

Instead of evaluating every pair of bodies, Barnes-Hut builds a quadtree and approximates sufficiently distant groups by their total mass and centre of mass. The tree is rebuilt for each acceleration calculation. Typical computational complexity is O(n log n), although this depends on the distribution of bodies and the opening criterion.

The direct implementation remains the numerical reference. Both algorithms use softened gravity and leapfrog integration.

The initial quadtree uses a leaf capacity of 4, a maximum depth of 32 and a minimum node size of 1e-9.

### Accuracy and opening angle

A smaller theta opens more nodes and improves accuracy at the cost of additional work. Theta = 0 disables internal-node approximations.

Initial single-threaded force calculation experiments with 10,000 bodies:

| Theta | Cloud time (ms) | Cloud RMS error (%) | Galaxy time (ms) | Galaxy RMS error (%) |
|---:|---:|---:|---:|---:|
| Direct | 267.844 | Reference | 256.485 | Reference |
| 0.0 | 472.476 | 0 | 472.515 | 0 |
| 0.2 | 70.438 | 0.0299 | 74.460 | 0.0266 |
| 0.3 | 49.302 | 0.0770 | 42.120 | 0.0717 |
| 0.5 | 18.089 | 0.2536 | 19.884 | 0.2515 |
| 0.7 | 10.616 | 0.6060 | 12.307 | 0.7989 |
| 1.0 | 8.362 | 1.5607 | 7.969 | 2.7609 |

These timings concern the standalone force calculation, not full simulation timesteps. RMS error measures instantaneous acceleration error relative to direct calculation; it does not establish long-term trajectory accuracy.

Theta = 0.5 is the default and is used in the following throughput experiments.

### Initial sequential throughput

| Bodies | Steps/s |
|---:|---:|
| 1,000 | 1,162.43 |
| 10,000 | 56.65 |
| 100,000 | 2.42 |

### Parallel Barnes-Hut

The same parallel execution context can distribute Barnes-Hut traversal across workers. Each worker reads the same tree and bodies, calculating acceleration for its assigned indices.

Initial parallel implementation, steps/s:

| Workers | 10,000 bodies | 100,000 bodies |
|---:|---:|---:|
| 1 | 31.43 | 1.71 |
| 2 | 50.14 | 3.69 |
| 4 | 84.62 | 5.94 |
| 8 | 115.71 | 7.39 |
| 12 | 138.67 | 8.35 |
| 24 | 158.91 | 10.69 |

The initial parallel implementation also regressed sequential performance. The traversal was subsequently changed to carry the target body through recursive calls rather than fetching it repeatedly. The opening criterion was reordered to evaluate the size/distance comparison before checking containment.

## 9. Quadtree construction

Several changes were made to reduce repeated work during tree construction and traversal:

- Calculate root bounds in one pass.
- Calculate mass and centre of mass directly in leaves and aggregate them from children in internal nodes.
- Cache squared node size and maximum bounds.

Construction timings before and after the changes:

| Bodies | Before (ms) | After (ms) | Nodes | Leaves | Depth |
|---:|---:|---:|---:|---:|---:|
| 1,000 | 0.210 | 0.217 | 628 | 453 | 6 |
| 10,000 | 1.332 | 1.512 | 6,287 | 4,564 | 8 |
| 100,000 | 14.918 | 11.610 | 66,803 | 48,060 | 11 |
| 1,000,000 | 173.265 | 198.614 | 638,938 | 460,690 | 12 |

Results are mixed. Caching additional values increases node storage by 24 bytes for the three Float64 fields. The million-body construction result is a regression, while the 100,000-body result improves. Construction alone is not a full simulation benchmark.

## 10. Code review and refactoring

The parallel executor now writes into disjoint ranges of a preallocated acceleration array. Its channel carries completion or exception notifications instead of intermediate arrays. Chunk boundary arithmetic uses Int64 intermediates to avoid overflow.

The simulation combines the first half-kick and drift into one pass, calculates new accelerations and then completes the second half-kick. This retains the kick-drift-kick integration scheme. Configuration is passed explicitly from the entry point rather than read from the environment inside the simulation.

Historical throughput during the review (steps/s):

| Revision | 10k, 1 worker | 10k, 12 | 10k, 24 | 100k, 1 | 100k, 12 | 100k, 24 |
|---|---:|---:|---:|---:|---:|---:|
| Initial parallel Barnes-Hut | 31.43 | 138.67 | 158.91 | 1.71 | 8.35 | 10.69 |
| Traversal changes | 54.76 | 175.30 | 201.35 | 2.29 | 10.57 | 12.88 |
| Quadtree changes | 58.89 | 173.00 | 207.00 | 2.52 | 11.11 | 12.83 |
| Direct result writes | — | 184.35 | 209.59 | — | 11.22 | 13.00 |
| Combined integration passes | 60.21 | 185.73 | 209.48 | 2.56 | 11.14 | 12.82 |
| Final reviewed implementation | 56.43 | 198.50 | 240.31 | 2.35 | 11.34 | 12.83 |

Missing values were not measured at that revision. Most of the improvement at 100,000 bodies came from the traversal changes. The later changes mainly simplify the implementation and reduce unnecessary allocations and memory traffic; small differences between individual runs are not conclusive.

### A surprising regression

An attempt to share the gravitational force kernel between direct calculation and Barnes-Hut caused a substantial performance regression. The change also introduced a squared softening constant and initially used `@[AlwaysInline]`.

| Experiment | 10k, 1 worker | 10k, 24 workers | 100k, 1 worker | 100k, 24 workers |
|---|---:|---:|---:|---:|
| Before refactoring | 60.21 | 209.48 | 2.56 | 12.82 |
| Shared kernel, forced inline | 31.34 | 165.83 | 1.20 | 8.72 |
| Removed inline annotation | 31.96 | 171.70 | 1.28 | 9.46 |
| Restored private kernel | 31.47 | 163.65 | 1.22 | 9.48 |
| Restored softening expression | 32.05 | 164.31 | 1.27 | 9.46 |
| Clean rebuild | 31.49 | 162.50 | 1.26 | 9.38 |
| Restored original physics.cr | 54.62 | 236.47 | 2.21 | 12.94 |

All values are steps/s. Restoring `physics.cr` recovered most or all of the lost throughput, even though Barnes-Hut was already using its own private force kernel. The exact cause is unknown. Compiler optimisation or code layout are possible explanations, but generated code was not inspected and thermal/frequency effects were not controlled.

The original direct force calculation is retained. Sharing a few lines of code is not worth this observed performance cost.

## 11. Current baseline (2026-11-29)

Code review complete. Barnes-Hut, theta = 0.5, 16 chunks per worker, 100 timesteps, deterministic default random cloud. The most recently confirmed TuneD profile was `throughput-performance`.

| Bodies | Workers | Steps | Elapsed (s) | Steps/s | Time/step (ms) |
|---:|---:|---:|---:|---:|---:|
| 10,000 | 1 | 100 | 1.772 | 56.43 | 17.72 |
| 10,000 | 12 | 100 | 0.504 | 198.50 | 5.04 |
| 10,000 | 24 | 100 | 0.416 | 240.31 | 4.16 |
| 100,000 | 1 | 100 | 42.528 | 2.35 | 425.28 |
| 100,000 | 12 | 100 | 8.820 | 11.34 | 88.20 |
| 100,000 | 24 | 100 | 7.796 | 12.83 | 77.96 |

Elapsed times and throughput are as reported by the program; rounding can introduce minor differences. Time per step is derived from the reported elapsed time.

The 24-worker configuration is 4.26x faster than sequential Barnes-Hut at 10,000 bodies and 5.46x faster at 100,000 bodies in this run.

### Historical progress at 10,000 bodies

| Implementation | Steps/s | Relative to sequential direct |
|---|---:|---:|
| Sequential direct | 4.17 | 1.00x |
| Parallel direct, automatic scaling | 6.83 | 1.64x |
| Parallel direct, explicit scaling | 28.10 | 6.74x |
| Parallel direct, smaller chunks | 30.30 | 7.27x |
| Initial sequential Barnes-Hut | 56.65 | 13.59x |
| Initial parallel Barnes-Hut | 158.91 | 38.11x |
| Current parallel Barnes-Hut | 240.31 | 57.63x |

The current result is 7.93x faster than the best historical parallel direct result. Barnes-Hut is an approximation, so this is a comparison of timestep throughput rather than identical numerical work. Hardware power settings were not held constant throughout the optimisation journey.

### Correctness

The last reported spec run after restoring the direct force kernel completed with 20 examples, 0 failures, 0 errors and 0 pending. The relative RMS force error reported by the 1,000-body test was 0.11482086344524478%. This is a separate test from the 10,000-body accuracy sweep above.

## Reproducing the benchmarks

```sh
crystal spec
mkdir -p bin
crystal build src/gravitas.cr --release -o bin/gravitas
```

Direct calculation worker/chunk sweep:

```sh
for workers in 1 2 4 6 8 12 24; do
  for chunks in 1 2 4 8 16; do
    BODIES=10000 WORKERS=$workers CHUNKS=$chunks \
      ALGORITHM=direct STEPS=100 ./bin/gravitas
  done
done
```

Current Barnes-Hut baseline:

```sh
for bodies in 10000 100000; do
  for workers in 1 12 24; do
    BODIES=$bodies WORKERS=$workers CHUNKS=16 \
      ALGORITHM=barnes-hut THETA=0.5 STEPS=100 \
      ./bin/gravitas
  done
done
```

Add `--galaxy` to use the galaxy scenario instead of the default random cloud. Simulation initialisation, including the first acceleration calculation, is excluded from the timed region. The HTTP server, serialisation and rendering are also excluded.

Keep the machine's power profile consistent when comparing results. Repeat measurements where possible, and compare the same scenario, body count, theta, step count and worker/chunk configuration. Unless otherwise stated, results above are individual runs, not averages.

## Next experiments

The next target is 30 timesteps per second at 100,000 bodies with theta = 0.5. The current 12.83 steps/s corresponds to approximately 78 ms per timestep. Reaching the target requires roughly a 2.34x improvement, before accounting for browser rendering or network overhead.

1. Vary leaf capacity to find a better balance between direct leaf interactions and tree traversal. Recheck force accuracy for each configuration.
2. Measure tree construction, traversal and integration separately.
3. Investigate quadtree allocation and memory layout if profiling identifies them as bottlenecks.
4. Examine the force kernel and generated machine code.
5. Evaluate body memory layout if memory traffic warrants it.
6. Benchmark full timesteps at one million bodies.

The default random cloud grows denser as body count increases, and the galaxy scenario uses a fixed central mass while the surrounding mass increases. Larger scenarios are therefore different physical systems as well as larger computational workloads. Keep this in mind when interpreting scaling and accuracy results.
