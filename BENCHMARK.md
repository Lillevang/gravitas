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

## 11. Post-refactoring baseline (2026-11-29)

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
| Post-refactoring parallel Barnes-Hut | 240.31 | 57.63x |

The post-refactoring result is 7.93x faster than the best historical parallel direct result. Barnes-Hut is an approximation, so this is a comparison of timestep throughput rather than identical numerical work. Hardware power settings were not held constant throughout the optimisation journey.

### Correctness

The last reported spec run after restoring the direct force kernel completed with 20 examples, 0 failures, 0 errors and 0 pending. The relative RMS force error reported by the 1,000-body test was 0.11482086344524478%. This is a separate test from the 10,000-body accuracy sweep above.

## 12. Leaf capacity tuning

The leaf capacity determines when subdivision stops and direct body interactions begin. Larger leaves reduce traversal overhead but increase the number of direct interactions.

100,000 bodies, 24 workers, 16 chunks per worker, theta = 0.5, 100 steps.

| Leaf capacity | Steps/s (initial sweep) |
|---:|---:|
| 1 | 9.23 |
| 2 | 11.21 |
| 4 | 13.17 |
| 8 | 15.59 |
| 16 | 16.88 |
| 32 | 14.90 |
| 64 | 12.63 |

A follow-up sweep used three runs per configuration:

| Capacity | Run 1 | Run 2 | Run 3 | Mean steps/s |
|---:|---:|---:|---:|---:|
| 8 | 15.57 | 15.31 | 15.27 | 15.38 |
| 12 | 17.02 | 16.68 | 16.68 | 16.79 |
| 16 | 16.86 | 16.67 | 16.82 | 16.78 |
| 20 | 16.34 | 16.41 | 16.28 | 16.34 |
| 24 | 15.83 | 16.03 | 16.01 | 15.96 |
| 32 | 14.96 | 14.90 | 15.03 | 14.96 |

### Accuracy

The existing 1,000-body force accuracy test was repeated at different capacities.

| Capacity | Relative RMS force error | Tests passing |
|---:|---:|---:|
| 4 | 0.114821% | 20/20 |
| 8 | 0.099895% | 20/20 |
| 16 | 0.067495% | 20/20 |
| 32 | 0.050398% | 20/20 |

Capacity 16 was selected as the default. It is effectively tied with 12 on measured throughput and reduces the measured force error by 41.2% relative to capacity 4. Accuracy at capacity 12 was not measured. The initial sweep showed a 28.2% throughput gain over capacity 4.

## 13. Per-phase profiling

Optional simulation profiling separates integration, tree construction and force traversal (including parallel execution). Initialisation is excluded. The Barnes-Hut engine itself still collects its two phase timings even when simulation profiling is disabled.

100,000 bodies, leaf capacity 16, theta = 0.5, 16 chunks per worker. All phase timings are milliseconds per timestep.

| Phase | 1 worker | 4 workers | 12 workers | 24 workers |
|---|---:|---:|---:|---:|
| Kick and drift | 0.136 | 0.184 | 0.216 | 0.258 |
| Tree construction | 7.010 | 9.048 | 10.490 | 12.043 |
| Force traversal | 324.832 | 101.796 | 59.351 | 46.899 |
| Final kick | 0.132 | 0.211 | 0.398 | 0.496 |
| Total | 332.111 | 111.240 | 70.456 | 59.697 |
| Steps/s | 3.01 | 8.99 | 14.19 | 16.75 |

At 24 workers, traversal accounts for 78.56% of the timestep and construction for 20.17%. Integration accounts for just 1.26%. Construction slows down as the number of workers increases, despite remaining sequential. Frequency changes, cache contention and GC are possible explanations, not established causes.

### Linux perf

Userspace-only cycle sampling works with the existing kernel security settings:

```sh
PROFILE=1 LEAF_CAPACITY=16 BODIES=100000 WORKERS=1 CHUNKS=16 \
  ALGORITHM=barnes-hut THETA=0.5 STEPS=100 \
  perf record -e cycles:u -F 999 -g ./bin/gravitas
perf report --stdio --no-children --percent-limit 0.5
```

The reported profile attributes 97.46% of sampled cycles to `BarnesHut#traverse`, including inlined contribution, array access and leaf detection. The recorded run achieved 2.99 steps/s. The separately supplied report showed approximately 44,000 samples; the recording output reported 35,006 samples, so these should not be assumed to be the exact same capture.

A separate `perf stat` run recorded the following userspace counters over 100 timesteps (including process initialisation):

| Counter | Count |
|---|---:|
| Cycles | 183,501,565,993 |
| Instructions | 265,972,956,798 |
| Cache references | 22,452,480,172 |
| Cache misses | 9,275,779,573 |
| Branches | 31,823,893,329 |
| Branch misses | 1,329,389,473 |

IPC was 1.45; the generic cache miss/reference ratio was 41.31% and branch miss ratio 4.18%. Events were multiplexed at approximately 83% running time, and CPU affinity was not controlled. Generic cache events are hardware-dependent and the ratio is not a measure of all memory accesses. These observations motivated an experiment with memory layout, rather than establishing a specific hardware bottleneck.

## 14. Flat quadtree

A second implementation stores 64-byte node structs inline in a contiguous array. Immediate children occupy contiguous ranges and leaves reference ranges in a shared body-index array. Node and body sizes (64 and 40 bytes respectively) were verified using `sizeof`.

Construction remains recursive and uses temporary quadrant buckets. Traversal remains recursive with the same opening criterion and force calculation. The original implementation remains available for comparison.

Construction tests verified body coverage, mass, centre of mass and matching node/leaf counts. The flat traversal equivalence spec also passed against the original Barnes-Hut implementation.

### Construction benchmark

Default random cloud, capacity 16, ten alternating builds per implementation after warm-up.

| Bodies | Original (ms) | Flat (ms) | Reported speedup | Nodes (both) | Leaves (both) |
|---:|---:|---:|---:|---:|---:|
| 1,000 | 0.122 | 0.059 | 2.09x | 189 | 142 |
| 10,000 | 0.562 | 0.362 | 1.55x | 1,452 | 1,089 |
| 100,000 | 6.108 | 5.473 | 1.12x | 20,983 | 15,730 |
| 1,000,000 | 118.821 | 115.977 | 1.02x | 181,843 | 136,272 |

Speedups are from the original benchmark output, computed before rounding timings. At one million bodies, the occupied node and index storage is approximately 14.9 MiB, excluding spare capacity and temporary allocations. These are construction-only measurements, not full simulation throughput.

### Full simulation comparison

Both implementations were built into the same binary and benchmarked with 100,000 bodies, capacity 16, theta = 0.5, 16 chunks per worker and 100 steps.

| Workers | Original elapsed (s) | Flat elapsed (s) | Original steps/s | Flat steps/s | Throughput gain |
|---:|---:|---:|---:|---:|---:|
| 1 | 31.176 | 25.423 | 3.21 | 3.93 | 22.4% |
| 12 | 6.893 | 5.181 | 14.51 | 19.30 | 33.0% |
| 24 | 6.060 | 4.536 | 16.50 | 22.05 | 33.6% |

Phase timings in milliseconds per timestep:

| Workers | Original build | Flat build | Original traversal | Flat traversal | Original total | Flat total |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 7.053 | 6.469 | 304.428 | 247.460 | 311.757 | 254.231 |
| 12 | 9.574 | 9.387 | 58.765 | 41.339 | 68.933 | 51.808 |
| 24 | 12.787 | 11.425 | 47.023 | 32.682 | 60.595 | 45.357 |

At 24 workers, traversal time fell by 30.5%, construction by 10.7% and total timestep time by 25.1%. Integration increased from 0.783 to 1.248 ms despite unchanged integration logic. The cause is unknown and the absolute cost remains small. Improved memory locality is a plausible explanation for the traversal improvement; comparative hardware counters have not yet been collected.

## 15. Current checkpoint (2026-11-29)

| Implementation (100,000 bodies, 24 workers) | Steps/s |
|---|---:|
| Initial parallel Barnes-Hut | 10.69 |
| Post-refactoring Barnes-Hut, capacity 4 | 12.83 |
| Tuned capacity 16, mean of three runs | 16.78 |
| Flat Barnes-Hut, capacity 16 | 22.05 |

Historical throughput has more than doubled since the initial parallel Barnes-Hut implementation. This is not a controlled comparison across all revisions. The latest same-binary comparison shows a 33.6% gain over the original tree.

The flat implementation currently takes 45.357 ms per timestep. The target is 33.333 ms (30 steps/s), requiring another 1.36x throughput improvement, or about 12.02 ms less per timestep. Construction accounts for 25.19% and traversal for 72.06% of current execution time.

The latest construction and traversal equivalence tests passed; an exact updated total spec count was not reported. No full million-body simulation benchmark has been run yet.

## 16. Tree-order traversal (2026-12-23)

Bodies were traversed in index order, which says nothing about where a body is. Building the tree already sorts the body indices by quadrant, so visiting bodies in that order makes each traversal follow nearly the same path as the one before it, and the nodes it needs are still in cache.

Same binary source apart from the visiting order, 100,000 bodies, capacity 16, theta = 0.5, 16 chunks per worker, 100 steps. The two binaries alternated; figures are means of three runs, except one worker, which is a single run.

| Workers | Index order steps/s | Tree order steps/s | Gain | Index order traversal (ms) | Tree order traversal (ms) |
|---:|---:|---:|---:|---:|---:|
| 1 | 3.64 | 5.13 | 41% | 267.5 | 187.9 |
| 12 | 18.66 | 26.43 | 42% | 43.3 | 28.1 |
| 24 | 21.51 | 26.90 | 25% | 33.8 | 24.9 |

A first attempt at this comparison ran with the battery near 20% and gave 13.7 steps/s for the committed code at 24 workers, against 22.05 in section 14. The governor reported `performance` throughout. With the battery at 30% and charging, the committed code was back at 21.5. The relative gain was the same in both runs, but absolute figures from a low battery are not comparable with anything else in this document.

## 17. Packed particles and parallel construction

Construction filled four temporary arrays of indices at every node. It now copies each body once into a 32-byte record of position, mass and body index, and partitions that array in place, using one scratch array of the same size. The partition is stable, so leaves sum their bodies in the same order as before. The buffers are kept between timesteps.

Each leaf therefore owns a contiguous range of records, and traversal reads those directly. The body array and the index array are no longer touched during traversal.

With several workers, the top of the tree is split on the calling thread until the subtrees are small enough, and the subtrees are built on the workers, each into its own node array. The arrays are then appended to the shared one and the child indices shifted.

At one worker, construction fell from 6.8 to 2.5 ms and traversal from 188.0 to 157.9 ms per step.

### Subtree size

Handing out many small subtrees was slower than building on one thread. 100,000 bodies, two runs each:

| Subtrees per worker | Build at 12 workers (ms) | Build at 24 workers (ms) |
|---|---:|---:|
| 8 | 3.2 to 3.4 | 8.3 to 8.8 |
| Single-threaded build | 3.7 to 3.8 | 4.7 |
| 1 | 2.3 to 2.4 | 3.2 |

Smaller subtrees need more levels split on the calling thread, and every subtree costs a Crystal `Fiber`. One subtree per worker is the setting used from here on.

With that setting the step took 27.5 ms at 24 workers and 28.1 ms at 12, about 36 steps/s, which passed the 30 steps/s target. From this point 12 and 24 workers perform the same.

## 18. Iterative traversal

The recursive traversal returned a pair of floats from every call. Replacing it with a loop over an explicit stack of node indices, with one running sum, gave the following. Means of three runs, one run at one worker.

| Workers | Recursive steps/s | Iterative steps/s | Recursive traversal (ms) | Iterative traversal (ms) |
|---:|---:|---:|---:|---:|
| 1 | 6.77 | 7.46 | 145.0 | 131.3 |
| 12 | 39.70 | 47.15 | 22.5 | 18.7 |
| 24 | 41.86 | 45.86 | 20.7 | 18.7 |

The single sum adds contributions in a different order than the recursive version, so results differ in the last bits.

## 19. Opening test on leaves

Up to here a leaf was always summed body by body, however far away it was. With contiguous leaves this made a small capacity much faster: at 24 workers capacity 4 gave 63.6 steps/s against 44.3 for capacity 16. On the original tree, 20,000 bodies and theta = 0.5, capacity 4 raises the RMS force error from 0.309% to 0.353%.

Applying the opening criterion to leaves as well gets the same saving without shrinking the leaves. A distant leaf is treated as one body at its centre of mass, like any other node. 12 workers, single runs:

| Capacity | Leaves always summed (steps/s) | Opening test on leaves (steps/s) |
|---:|---:|---:|
| 2 | 57.16 | 50.74 |
| 4 | 53.61 | 52.87 |
| 8 | 51.14 | 54.88 |
| 16 | 39.10 | 58.30 |
| 32 | 24.53 | 51.43 |

Capacity 16 remains the default.

### Accuracy

The flat implementation now approximates more than the original tree does at the same theta. RMS force error against direct summation, 20,000 bodies, capacity 16:

| Theta | Random cloud | Galaxy |
|---:|---:|---:|
| 0.0 | 0.0000% | 0.0000% |
| 0.2 | 0.0442% | 0.0440% |
| 0.3 | 0.1104% | 0.1139% |
| 0.5 | 0.3518% | 0.3917% |
| 0.7 | 0.8360% | 1.1106% |
| 1.0 | 2.1375% | 3.7088% |

Before the change the error at theta = 0.5 was 0.3090% for the random cloud and 0.3516% for the galaxy. The equivalence spec against the original implementation now runs at theta = 0, where neither approximates, and a second spec bounds the error at theta = 0.5.

## 20. Leaf loop

Two changes to the loop that sums a leaf's bodies.

The loop skipped the body the force is calculated for. That body has distance zero, and softening keeps the factor finite, so its contribution is exactly zero and the test can go. This was worth about 2%, which is inside the run-to-run spread.

The leaf's coordinates and masses are also written to three separate arrays as each leaf is created, and the loop handles four bodies at a time with four separate sums. LLVM turns that into vector instructions, two lanes wide for the default x86-64 target and four with `--mcpu native`.

| Workers | Scalar loop steps/s | Four lanes steps/s | Four lanes, `--mcpu native` steps/s |
|---:|---:|---:|---:|
| 1 | 12.10 | 13.24 | 14.20 |
| 12 | 70.91 | 72.88 | 79.08 |

Means of two runs at one worker and three at 12. `--mcpu native` on the scalar loop alone gave 12.38 steps/s at one worker. The resulting binary only runs on CPUs with the same instruction sets.

Capacity 16 is still a good choice with the vector loop. At one worker with the native build, capacities 8, 12, 16, 24 and 32 gave 13.26, 13.92, 14.13, 14.29 and 14.08 steps/s.

## 21. One-pass top split

With traversal down to about 11 ms, the 1.9 ms of construction at 12 workers was mostly single-threaded. Per-step phase timings from a temporarily instrumented build:

| Phase | 12 workers (ms) | 24 workers (ms) |
|---|---:|---:|
| Bounding box and copying bodies | 0.43 | 0.47 |
| Splitting the top levels | 0.83 | 1.20 |
| Building subtrees on the workers | 0.57 | 0.44 |
| Appending subtrees | 0.15 | 0.20 |

Splitting the top levels partitioned all bodies once per level. The replacement sorts the bodies straight into the 64 cells of a grid three levels deep, with one counting pass and one scatter pass, and creates the top nodes from the cell counts.

My first version found each body's cell by descending three levels, as the partition does. It made construction slower: 3.5 ms at 12 workers in the default build. The key pass alone took 1.98 ms per step in the default build and 0.29 ms with `--mcpu native`, and writing the descent without branches did not change that. I have not found out why.

The version that stayed precomputes where the eight columns and rows start, using the same additions that give the child nodes their coordinates, and counts how many starts lie at or below the body. That is the same binary search without branches, and it runs at the same speed in both builds.

| Workers | Build before (ms) | Build after (ms) | Steps/s before | Steps/s after |
|---:|---:|---:|---:|---:|
| 12 | 1.91 | 1.79 | 73.4 | 75.0 |
| 24 | 2.59 | 2.03 | 73.3 | 75.8 |

Means of two runs. The gain is small because the two passes over the bodies and the bounding box still run on one thread.

## 22. Current checkpoint (2026-12-23)

The committed code from section 15 against the current code, built with and without `--mcpu native`. 100,000 bodies, random cloud, capacity 16, theta = 0.5, 16 chunks per worker, 100 steps, the three binaries alternating. Means of three runs, single runs at one worker.

| Workers | Section 15 steps/s | Current steps/s | Current, native steps/s |
|---:|---:|---:|---:|
| 1 | 3.74 | 13.28 | 13.98 |
| 12 | 19.16 | 74.85 | 78.20 |
| 24 | 21.73 | 76.24 | 79.66 |

Phase timings in milliseconds per timestep, default build:

| Workers | Build, section 15 | Build, current | Traversal, section 15 | Traversal, current | Total, section 15 | Total, current |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 6.80 | 2.66 | 260.57 | 72.28 | 267.71 | 75.30 |
| 12 | 9.54 | 1.79 | 41.60 | 11.17 | 52.20 | 13.37 |
| 24 | 11.52 | 2.01 | 33.17 | 10.50 | 46.01 | 13.12 |

Other workloads at 12 workers:

| Workload | Section 15 steps/s | Current steps/s | Current, native steps/s |
|---|---:|---:|---:|
| Galaxy, 100,000 bodies | 18.60 | 71.34 | 74.57 |
| Random cloud, 10,000 bodies | 252.2 | 627.1 | 649.9 |
| Random cloud, 1,000,000 bodies | 0.72 | 5.42 | 5.57 |

The galaxy and 10,000-body figures are means of two runs and the million-body figures are single runs.

At 24 workers the step takes 13.1 ms, against the 33.3 ms target, and throughput is 3.5 times that of section 15. Part of that comes from the opening test on leaves, which also raised the RMS force error from 0.31% to 0.35%. Traversal accounts for 80% of the step and construction for 15%.

Scaling from 1 to 12 workers is 5.6 times, and going from 12 to 24 adds nothing measurable. I have not investigated whether the 12 threads land on 12 different cores.

All 28 specs pass, including new ones for the parallel build, for rebuilding a tree in place and for identical accelerations at 1, 2 and 24 workers.

## 23. Serving and the galaxy scenario (2026-12-24)

### Serving

The browser view had not kept up with the simulation. With 100,000 bodies at 12 workers, a timestep took about 13 ms, but the page reported 84 to 112 ms per frame. `/step` alone took 39 to 50 ms measured with `curl`, because it wrote 5.8 MB of JSON, and the page then drew every body as a canvas path.

`/step` now returns the positions as 32-bit floats, 800,000 bytes for 100,000 bodies, and the masses are fetched once from `/masses`. The page adds the bodies into a brightness buffer and writes it to the canvas as one image.

| | JSON and canvas paths | Floats and pixel buffer |
|---|---:|---:|
| `/step` with `curl` (ms) | 39 to 50 | 18 to 20 |
| Fetch in the page (ms) | not measured separately | about 18 |
| Draw in the page (ms) | not measured separately | 1.7 to 2.5 |
| Whole frame in the page (ms) | 84 to 112 | about 21 |

Measured in headless Chromium at 921 by 1012 pixels, with the server built with `--mcpu native`. The two columns also differ in scenario: the first was measured with the old galaxy and the second with the new one described below, whose timestep is about 2 ms slower.

### Galaxy scenario

The old galaxy gave every body the orbital speed for the central mass alone. With 100,000 bodies the disc weighed about 25 times the central mass, so the bodies were far too slow for the gravity they felt. In a 20,000-body run the radius holding half the bodies went from 71 to 32 in 500 steps and reached 286 by step 3,000, with bodies thrown out past 48,000.

The new one sets each body's speed from the central mass plus the disc mass inside its radius, uses an exponential disc, and adds a small random velocity. The disc's total mass is a parameter, 30% of the central mass by default, so a body's mass now depends on the body count. At 50,000 bodies the radius holding half the bodies stayed between 38.4 and 40.4 over 4,000 steps, and spiral arms formed and lasted.

A disc as heavy as the central mass also held together but its arms had mostly dissolved by step 3,000, and at twice the central mass bodies were thrown out past 9,000.

Galaxy figures before this section, including those in section 22, are for the old scenario, which is kept as `--collapse`. The new one runs at 63 to 68 steps/s at 12 workers with the native build, against 74.6 for the old.

## 24. One tree walk per leaf (2026-12-24)

Bodies in the same leaf accept nearly the same nodes, so the tree is now walked once per leaf. The walk builds a list of everything that acts on the leaf: distant nodes as one point mass each, and the bodies of nearby leaves one by one. Each body in the leaf then sums that list.

The opening test has to hold for every body in the leaf. It measures the distance to a node from the nearest point of the rectangle around the leaf's bodies, and always opens a node that touches the rectangle. That is stricter than the per-body test, so each body sums more entries than before and the force error drops. For the random cloud at 100,000 bodies the average list has 282 entries.

### Getting the sum vectorised

The first version was slower than what it replaced: 10.9 steps/s at one worker against 13.9, and `--mcpu native` made no difference. The disassembly showed only scalar square roots. The loop with four lanes and four running sums from section 20, moved into its own function over the list, was no longer turned into vector instructions. Wrapping index arithmetic did not change that.

Splitting the work into two loops did. The first calculates every contribution and stores it, with no running sum, so its iterations are independent and the compiler vectorises it: two lanes in the default build, eight with `--mcpu native` on this CPU, which has AVX-512. The second loop adds the stored contributions with four running sums.

Per-step timings from an instrumented build of the first version, at one worker, were 21 ms for the tree walks and 80 ms for the sums, over 29.2 million interactions.

### Results

100,000 bodies, random cloud, capacity 16, theta = 0.5, 16 chunks per worker, 100 steps, binaries alternating. Means of three runs, two at one worker.

| Workers | Per body steps/s | Per leaf steps/s | Per body, native steps/s | Per leaf, native steps/s |
|---:|---:|---:|---:|---:|
| 1 | 13.10 | 14.78 | 13.77 | 20.45 |
| 12 | 69.32 | 85.80 | 75.26 | 106.07 |
| 24 | 72.92 | 93.67 | 76.35 | 118.79 |

Traversal at 24 workers with the native build went from 10.4 to 5.9 ms and the step from 13.1 to 8.4 ms. With the vector loop, 24 workers are now faster than 12.

Other workloads with the native build:

| Workload | Workers | Per body steps/s | Per leaf steps/s |
|---|---:|---:|---:|
| Galaxy, 100,000 bodies | 12 | 65.8 | 98.9 |
| Collapse, 100,000 bodies | 12 | 73.1 | 105.9 |
| Random cloud, 10,000 bodies | 12 | 688.1 | 783.2 |
| Random cloud, 1,000,000 bodies | 24 | 5.60 | 9.53 |

Means of two runs, single runs for the million bodies.

RMS force error at theta = 0.5 and 20,000 bodies fell from 0.3518% to 0.3159% for the random cloud.

Capacity 16 is still the best choice. At one worker with the native build, capacities 8, 16, 32, 48 and 64 gave 18.2, 22.4, 20.8, 18.5 and 16.8 steps/s. Larger leaves share a walk between more bodies but have a larger rectangle, which lengthens the list. They are also more accurate: 0.275% at capacity 32.

At one worker with the native build the tree walks are now a little under half of traversal, if they still cost what they did in the instrumented build.

## 25. The rest of the step, and a free-running server (2026-12-25)

All figures in this section were measured on battery, at 89% to 93% charge, with the native build. Compare them with each other and not with earlier sections.

### Velocity updates and the result array

The two loops that update velocities and positions ran on one thread, and traversal allocated a new result array every step. The array is now reused, and the loops run on the workers in at most 8 parts.

| Workers | Kick and drift before (ms) | After (ms) | Final kick before (ms) | After (ms) |
|---:|---:|---:|---:|---:|
| 12 | 0.24 | 0.13 | 0.59 | 0.30 |
| 24 | 0.29 | 0.25 | 0.71 | 0.40 |

Single profiled runs.

### Construction passes on the workers

The bounding box, the counting pass and the scatter pass of section 21 are now divided into slices of consecutive bodies. Each slice counts its own bodies per grid cell and is then given its own range within every cell, after the slices before it, so the order within a cell is unchanged.

How many slices matters, and more is not better. Construction time per step, means of two runs:

| Slices | 12 workers (ms) | 24 workers (ms) |
|---:|---:|---:|
| 1 | 2.28 | 2.69 |
| 4 | 1.67 | 2.48 |
| 8 | 1.56 | 2.43 |
| 12 | 1.44 | 2.67 |
| 24 | 1.46 | 3.49 |

With 24 workers, 24 slices made construction slower than one thread did. I have not found out why handing out short pieces of work costs so much more with 24 workers than with 12; the same showed up for subtree size in section 17. The limit is set to 8.

### Results

100,000 bodies, random cloud, capacity 16, theta = 0.5, 16 chunks per worker, 100 steps, binaries alternating, means of three runs.

| Workers | Before steps/s | After steps/s | Build before (ms) | Build after (ms) | Step before (ms) | Step after (ms) |
|---:|---:|---:|---:|---:|---:|---:|
| 12 | 105.4 | 114.6 | 2.15 | 1.37 | 9.49 | 8.73 |
| 24 | 115.6 | 115.7 | 2.36 | 2.46 | 8.65 | 8.64 |

At 12 workers the step is 9% faster. At 24 workers there is no gain: the faster velocity updates are offset by slightly slower construction. An earlier run of the same comparison, before the slice minimum was raised from 4,096 to 8,192 bodies, gave 13% at 12 workers and 3% at 24. With 10,000 bodies the two versions are within 2% of each other.

12 and 24 workers are now equally fast.

### Free-running server

The server stepped the simulation once per request, so the page's frame rate limited the simulation to about 40 steps/s. The simulation now runs on a thread of its own for as long as a page keeps asking for positions, and a request is answered between two timesteps with the positions at that moment. It stops half a second after the last request.

In headless Chromium with the galaxy at 100,000 bodies and 12 workers, the page showed 94 to 97 steps/s at 62 to 71 frames per second.

### Drawing with WebGL

The page built its picture in JavaScript, with a loop over every pixel per frame. In a 921 by 1012 window that took 3 to 5 ms, but at about 2400 by 1300 in Firefox it took 19 ms and held the page at 31 frames per second.

The picture is now built on the graphics card: the bodies are drawn as points that add up to a density, the trail is kept in a texture that fades, and a last pass turns brightness into colour. In the headless browser the draw call returns in 0.1 to 0.3 ms and the page showed 91 to 101 frames per second at 95 to 102 steps/s. That figure only covers handing the work to the graphics card, not the time it spends on it, and I have not measured the full-screen case that was slow.

## 26. Force factor in 32-bit floats (2026-12-25)

The first pass of the sum in section 24 calculates a mass divided by a distance cubed for every interaction, which costs a square root and a division. That part now runs in 32-bit floats. The difference in position is still taken in 64 bits and the sums are kept in 64 bits.

Measured on battery, like section 25.

### Two versions that did not stay

Storing the interaction list itself as 32-bit floats, with positions relative to the centre of the leaf, was the first attempt. It was fast, but less accurate than I had estimated. At theta = 0 one body in a 6,000-body cloud was off by 5e-6 of its acceleration: it had a close neighbour, and the difference between two nearby 32-bit positions has few digits left.

Taking the difference in 64 bits and converting it fixed the accuracy, and ran at less than half the speed: 12.1 steps/s at one worker against 26.1. `Float64#to_f32` checks for overflow and can raise, and a loop that can raise is not vectorised. With the unchecked `to_f32!` the loop is vectorised again and as fast as the all-32-bit version.

### Results

100,000 bodies, random cloud, capacity 16, theta = 0.5, 16 chunks per worker, 100 steps, native build, binaries alternating. Means of three runs, two at one worker.

| Workers | 64-bit steps/s | 32-bit factor steps/s | Traversal, 64-bit (ms) | Traversal, 32-bit factor (ms) |
|---:|---:|---:|---:|---:|
| 1 | 21.1 | 26.4 | 44.4 | 34.9 |
| 12 | 128.4 | 144.7 | 6.49 | 5.57 |
| 24 | 132.2 | 132.2 | 5.20 | 4.58 |

At 24 workers traversal is 12% faster, but construction took 2.27 ms in the new binary against 1.92 ms in the old, and the step came out the same. Construction code is identical in the two binaries and I do not know where the difference comes from. An earlier set of runs gave 124.0 against 130.9 steps/s at 24 workers. 12 workers are now faster than 24.

With 12 workers the galaxy went from 106.3 to 117.5 steps/s and a million bodies from 9.22 to 10.71.

With the default x86-64 target the gain at one worker is smaller, 15.4 to 17.3 steps/s. The all-32-bit version reached 21.9 there, since it has no conversion in the loop.

### Accuracy

At theta = 0.5 the RMS force error is unchanged: 0.3159% for the random cloud at 20,000 bodies, to four digits. At theta = 0 the worst body is off by 6e-6 of its own acceleration and the RMS error rounds to zero at the four decimals the benchmark prints. The all-32-bit version had 1e-6 RMS and 5.7e-5 for the worst body.

The theta = 0 spec against the original implementation now allows a difference of 1e-5 of the typical acceleration.

## 27. All stages on mains, and why 24 workers lost to 12 (2026-12-25)

### The stages measured together

Sections 16 to 26 were measured on three days and in different power states. This is one run of the binaries I still have from each stage, on mains with the battery at 77% and charging. 100,000 bodies, random cloud, capacity 16, theta = 0.5, 16 chunks per worker, 100 steps, binaries alternating, median of three runs.

| Stage | Section | 12 workers steps/s | 24 workers steps/s |
|---|---:|---:|---:|
| Flat tree | 15 | 19.2 | 21.1 |
| Tree-order traversal | 16 | 26.7 | 27.2 |
| Packed bodies, iterative walk | 18 | 46.9 | 45.8 |
| Opening test on leaves, vector loop | 22 | 73.5 | 74.8 |
| One tree walk per leaf, native | 24 | 112.2 | 122.9 |
| 32-bit force factor, native | 26 | 137.4 | 129.0 |

The figures agree with the earlier sections to within a few percent, and with the battery runs of sections 25 and 26. A first pass of this run came out about 20% low across the board while something else on the machine was using the disk, and I discarded it.

Direct summation with the current binary took 26.4 s per step on one thread (0.038 steps/s, 2 steps) and 3.45 s on 24 (0.29 steps/s, 6 steps). The first parallel Barnes-Hut from section 15 (10.69 steps/s) no longer exists as a binary and was not measured again. The original tree as it is now, with capacity 16, did 16.2 steps/s at 24 workers.

### 24 workers against 12

The last row is the odd one: 24 workers were slower than 12. Traversal was faster with 24, 4.96 against 5.76 ms, but construction took 2.16 ms against 1.09.

Pinning did not explain it. Means of three runs:

| Workers | Allowed CPUs | Steps/s | Construction (ms) | Traversal (ms) |
|---:|---|---:|---:|---:|
| 12 | all | 140.3 | 1.09 | 5.76 |
| 12 | one thread on each of the 12 cores | 127.2 | 1.27 | 6.26 |
| 12 | both threads of 6 cores | 110.5 | 1.27 | 7.53 |
| 24 | all | 128.6 | 2.16 | 4.96 |
| 24 | one thread on each of the 12 cores | 129.3 | 1.46 | 5.92 |

Left alone, the kernel already spreads 12 workers over 12 cores, and does it better than my pinning. I do not know why pinning costs 9%; the main thread then shares a core with a worker, which may be it. The second thread of each core is worth about 14% in traversal.

The same runs give a rough measure of the two kinds of core. Median of three runs, with the workers confined to one kind:

| Workers | Allowed CPUs | Steps/s |
|---:|---|---:|
| 4 | one thread on each Zen 5 core | 79.1 |
| 8 | both threads of the Zen 5 cores | 95.2 |
| 8 | one thread on each Zen 5c core | 113.9 |
| 16 | both threads of the Zen 5c cores | 125.9 |

Per core that is 19.8 steps/s for a Zen 5 core and 14.2 for a Zen 5c core, so the small core did about 72% of the work of the large one here. The second thread added 20% on the Zen 5 cores and 11% on the Zen 5c cores. The third run of this set was slower throughout than the first two, so these are rough.

Counting context switches did explain it. Per 100 steps:

| Workers | Construction (ms) | Voluntary context switches | Kernel time (s) |
|---:|---:|---:|---:|
| 8 | 1.00 | 30,841 | 0.10 |
| 12 | 1.07 | 52,548 | 0.27 |
| 16 | 1.22 | 82,376 | 0.53 |
| 20 | 1.87 | 123,678 | 1.21 |
| 24 | 2.24 | 188,870 | 2.32 |

Twice the workers gave 3.6 times the context switches and nearly nine times the kernel time. A step hands out a few hundred pieces of work, and at 24 workers the threads went to sleep 1,900 times per step.

10,000 bodies showed the same thing without anything else in the way. One run each:

| Workers | Pieces of traversal per step | Steps/s | Traversal (ms) | Context switches per step |
|---:|---:|---:|---:|---:|
| 12 | 192 | 880 | 0.59 | 571 |
| 12 | 384 | 602 | 1.11 | 1,079 |
| 12 | 768 | 210 | 4.23 | 4,549 |
| 16 | 256 | 435 | 1.51 | 1,986 |
| 20 | 320 | 217 | 3.67 | 5,021 |
| 24 | 384 | 154 | 5.38 | 7,258 |
| 24 | 96 | 453 | 1.12 | 2,157 |
| 24 | 24 | 602 | 0.56 | 1,294 |

At 24 workers and 384 pieces the threads slept 19 times for each piece of work, and the run was nearly six times slower than at 12 workers.

In Crystal's scheduler every `spawn` into a parallel execution context ends in `wake_scheduler`, which wakes one sleeping thread unless another is already looking for work. My reading is that with short pieces the woken thread usually finds the piece already taken and goes back to sleep, and that more threads means more of them asleep to be woken. The counts above are measured, but the mechanism is a hypothesis: I read it in the standard library source and did not trace it in a running program.

### Two changes

- Construction and the update of the bodies now run on their own set of at most 8 workers. They hand out 8 pieces or fewer at a time, so the other threads only added wake-ups.
- A piece of traversal covers at least 256 bodies. This changes nothing at 100,000 bodies, where the pieces were already larger.

Before and after, alternating. Means of three runs at 100,000 bodies and of two at 10,000 and for the galaxy, single runs at a million.

| Workload | Workers | Before steps/s | After steps/s |
|---|---:|---:|---:|
| Random cloud, 100,000 bodies | 12 | 135.5 | 136.9 |
| Random cloud, 100,000 bodies | 16 | 140.2 | 143.7 |
| Random cloud, 100,000 bodies | 24 | 127.4 | 139.9 |
| Galaxy, 100,000 bodies | 12 | 118.7 | 118.0 |
| Galaxy, 100,000 bodies | 24 | 112.1 | 123.8 |
| Random cloud, 10,000 bodies | 12 | 832 | 1,390 |
| Random cloud, 10,000 bodies | 24 | 148 | 1,370 |
| Random cloud, 1,000,000 bodies | 12 | 10.66 | 10.58 |
| Random cloud, 1,000,000 bodies | 24 | 11.62 | 11.65 |

At 24 workers and 100,000 bodies the context switches fell from 1,760 to 372 per step, kernel time from 1.96 to 0.18 s per 100 steps, and construction from 2.18 to 1.65 ms. 24 workers are now a little faster than 12, and 16 a little faster than both, though the three are within the run-to-run spread of this machine.

Construction at 24 workers is still 0.5 ms slower than at 12, and I have not found out why.

All 28 specs pass, also with capacities 1 and 4.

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

Historical Barnes-Hut baseline (capacity 4):

```sh
for bodies in 10000 100000; do
  for workers in 1 12 24; do
    LEAF_CAPACITY=4 BODIES=$bodies WORKERS=$workers CHUNKS=16 \
      ALGORITHM=barnes-hut THETA=0.5 STEPS=100 \
      ./bin/gravitas
  done
done
```

Add `--galaxy` to use the galaxy scenario instead of the default random cloud. Galaxy figures up to and including section 22 were measured with the scenario that is now `--collapse`. Simulation initialisation, including the first acceleration calculation, is excluded from the timed region. The HTTP server, serialisation and rendering are also excluded.

Keep the machine's power profile consistent when comparing results. Repeat measurements where possible, and compare the same scenario, body count, theta, step count and worker/chunk configuration. Unless otherwise stated, results above are individual runs, not averages.

Flat versus original, current checkpoint:

```sh
for workers in 1 12 24; do
  for algorithm in barnes-hut barnes-hut-flat; do
    PROFILE=1 LEAF_CAPACITY=16 BODIES=100000 \
      WORKERS=$workers CHUNKS=16 ALGORITHM=$algorithm \
      THETA=0.5 STEPS=100 ./bin/gravitas
  done
done
```

Construction-only comparison:

```sh
LEAF_CAPACITY=16 crystal run benchmarks/flat_quadtree.cr --release
```

Current checkpoint (section 22). Build the section 15 binary from commit `f7a4d85` and alternate it with the current one:

```sh
crystal build src/gravitas.cr --release -o bin/gravitas
crystal build src/gravitas.cr --release --mcpu native -o bin/gravitas-native

for workers in 1 12 24; do
  for binary in gravitas gravitas-native; do
    PROFILE=1 LEAF_CAPACITY=16 BODIES=100000 \
      WORKERS=$workers CHUNKS=16 ALGORITHM=barnes-hut-flat \
      THETA=0.5 STEPS=100 ./bin/$binary
  done
done
```

Force error of the flat implementation against direct summation:

```sh
BODIES=20000 crystal run benchmarks/flat_barnes_hut.cr --release
BODIES=20000 crystal run benchmarks/flat_barnes_hut.cr --release -- --galaxy
```

Run on mains power with a charged battery. Section 16 describes a run at about 20% battery that was 37% slower with the governor still reporting `performance`.

## Next experiments

The 30 timesteps per second target at 100,000 bodies and theta = 0.5 is met with a wide margin (sections 22 and 24). Traversal is about 70% of the step, so most of what is left is there.

1. Find out why construction is still 0.5 ms slower at 24 workers than at 12 (section 27), and why pinning 12 workers to 12 cores is slower than leaving them alone. Trace the scheduler to confirm or reject the wake-up explanation.
2. Collect hardware counters for the section 15 binary and the current one, with controlled CPU affinity, to confirm that the gains are cache misses and see what remains.
3. Make the tree walks cheaper. Sibling leaves repeat most of each other's walk; a walk that descends the tree once and hands each node's accepted list down to its children would share that work. In a profile at 12 workers the walk is 42% of the samples and the sums 38%.
4. `InteractionList#reserve` shows up with 8% of the samples in that profile, which is more than growing a list should cost. Find out what the compiler placed there.
5. Find out why descending three levels per body was seven times slower in the default build than with `--mcpu native` (section 21).

### Deferred compiler investigation

The force-kernel refactoring regression in section 10 remains unexplained. Restoring `physics.cr` recovered performance even after the private Barnes-Hut kernel had already been restored. Compiler code generation is a hypothesis, not a confirmed root cause.

- Build good and bad binaries differing only in `physics.cr`.
- Alternate runs pinned to the same CPU, with consistent power settings.
- Compare instructions, cycles, cache and branch events using `perf stat`.
- Verify that traversal and force interaction counts match.
- Use `perf record` and `perf annotate` to locate differences, then compare LLVM IR and disassembly of the hot functions.
- If reproducible, isolate a minimal Crystal/LLVM reproducer and test optimisation levels.

The default random cloud grows denser as body count increases, and the galaxy scenario uses a fixed central mass while the surrounding mass increases. Larger scenarios are therefore different physical systems as well as larger computational workloads. Keep this in mind when interpreting scaling and accuracy results.
