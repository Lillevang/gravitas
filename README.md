# Gravitas

A small N-body gravity simulator written in Crystal.

I've followed Crystal for years without really building anything substantial in it. Gravitas is an excuse to change that, combine it with my interest in astronomy, and explore Crystal's approach to parallelism.

The simulation is fairly simple. Bodies attract each other through Newtonian gravity, and a leapfrog integrator advances their positions and velocities. Watching the resulting systems evolve is surprisingly mesmerising.

## Running it

You'll need Crystal 1.22.3 or later. There are no external dependencies.

```sh
crystal run src/gravitas.cr --release -- serve
```

Open http://127.0.0.1:8080.

The default scenario is a randomly distributed cloud of bodies. For something a little more interesting, try the rotating stellar disk:

```sh
crystal run src/gravitas.cr --release -- serve --galaxy
```

With `--collapse` the disk is far too heavy for its own rotation. It falls in on itself and throws bodies out:

```sh
crystal run src/gravitas.cr --release -- serve --collapse
```

Use Space to pause, T to toggle trails and the mouse wheel to zoom.

## Performance

The current implementation calculates the gravitational interaction between every pair of bodies. It's straightforward but scales quadratically, which makes it a good baseline for experimenting with parallelism and more efficient algorithms.

Run the simulation without the browser to benchmark the physics engine:

```sh
crystal run src/gravitas.cr --release
```

Tests can be run with:

```sh
crystal spec
```

## Where this is going

I'm curious to see how far Crystal can take this on ordinary hardware.

The first step is parallelising the existing force calculation and measuring how it scales across CPU cores. After that, I'll explore spatial partitioning and the Barnes-Hut algorithm.

I'd like to get to the point where several hundred thousand bodies can interact in real time. There is probably quite a bit to learn between here and there.

For now, it's a simple two-dimensional simulation using normalised units and gravitational softening. Scientific accuracy isn't the primary goal, but the underlying physics should be sound.

## License

MIT
