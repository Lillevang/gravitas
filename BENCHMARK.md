v# Benchmarks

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
|---|---:|---|---:|
| Zen 5 | 4 | 0-3, 12-15 | 5.16 GHz |
| Zen 5c | 8 | 4-11, 16-23 | 3.29 GHz |

The two core groups also have separate L3 cache domains.

The earlier benchmarks were run with Fedora's `balanced-battery` TuneD profile. Subsequent experiments were conducted after investigating the system's power settings.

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

## 6. Results so far

10,000 bodies, direct gravitational force calculation.

| Implementation | Steps/s | Relative speedup |
|---|---:|---:|
| Sequential | 4.17 | 1.00x |
| Parallel, automatic scaling | 6.83 | 1.64x |
| Parallel, explicit scaling | 28.10 | 6.74x |
| Parallel, smaller chunks | 30.30 | 7.27x |

The fastest configuration performs approximately 3.03 billion gravitational interaction evaluations per second.

Power settings were not held constant throughout all experiments, so the table represents the optimisation journey rather than a strictly controlled comparison.

## 7. Interactive simulation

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

## Reproducing the benchmarks

```sh
crystal spec
crystal build src/gravitas.cr --release -o bin/gravitas

for workers in 1 2 4 6 8 12 24; do
  for chunks in 1 2 4 8 16; do
    echo "Workers: $workers, chunks per worker: $chunks"

    BODIES=10000 WORKERS=$workers CHUNKS=$chunks \
      ./bin/gravitas
  done
done
```

Keep the machine's power profile consistent when comparing results. Repeat measurements where possible.

## Next experiment: Barnes-Hut

Parallelism has taken us quite far without changing the underlying algorithm. However, another order of magnitude in body count requires two orders of magnitude more computation.

The next step is to implement a quadtree and the Barnes-Hut approximation, reducing the typical computational complexity from O(n²) to O(n log n).

The direct implementation will remain available as a reference for both performance and numerical accuracy.

The next target is an interactive simulation of 100,000 bodies.
