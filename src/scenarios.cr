module Gravitas
  module Scenarios
    def self.random_cloud(count : Int32, seed : Int32 = 42)
      rng = Random.new(seed)

      Array(Body).new(count) do
        Body.new(
          rng.rand(-100.0..100.0),
          rng.rand(-100.0..100.0),
          rng.rand(-0.5..0.5),
          rng.rand(-0.5..0.5),
          rng.rand(0.5..2.0)
        )
      end
    end

    # A rotating disc of bodies around a central mass at rest. The disc
    # thins out exponentially from the centre, over `scale_length`, and
    # lies between `inner_radius` and `radius`.
    #
    # The bodies share `disc_mass` between them, so a body's mass depends
    # on how many there are. A disc much heavier than the default, relative
    # to the central mass, pulls itself apart within a few rotations.
    #
    # Each body moves at the speed of a circular orbit around everything
    # nearer the centre than itself: the central mass and the part of the
    # disc inside its own radius. `dispersion` adds a random velocity of
    # that fraction of the orbital speed. Spiral arms form by themselves;
    # more dispersion gives fewer and broader ones.
    def self.galaxy(
      count : Int32,
      seed : Int32 = 42,
      central_mass : Float64 = 5000.0,
      radius : Float64 = 100.0,
      scale_length : Float64 = radius / 4.0,
      dispersion : Float64 = 0.05,
      disc_mass : Float64 = central_mass * 0.3,
      inner_radius : Float64 = radius / 20.0,
    )
      rng = Random.new(seed)

      # Radius, angle and mass of each disc body.
      disc = Array({Float64, Float64, Float64}).new(Math.max(count - 1, 0)) do
        r = 0.0

        # The sum of two exponential samples has the density
        # r * exp(-r / scale_length), which is an exponential disc's share
        # of bodies at radius r.
        loop do
          r = -scale_length * (Math.log(1.0 - rng.rand) + Math.log(1.0 - rng.rand))

          break if r >= inner_radius && r <= radius
        end

        {r, rng.rand(0.0..2.0 * Math::PI), rng.rand(0.5..2.0)}
      end

      disc.sort_by!(&.[0])

      unless disc.empty?
        factor = disc_mass / disc.sum(&.[2])
        disc.map! { |(r, angle, mass)| {r, angle, mass * factor} }
      end

      bodies = [
        Body.new(0.0, 0.0, 0.0, 0.0, central_mass),
      ]

      enclosed_mass = central_mass

      disc.each do |(r, angle, mass)|
        r2 = r * r + Physics::SOFTENING ** 2

        speed = Math.sqrt(
          Physics::G * enclosed_mass * r * r /
          (r2 * Math.sqrt(r2))
        )

        radial = speed * dispersion * normal(rng)
        tangential = speed * (1.0 + dispersion * normal(rng))

        cos = Math.cos(angle)
        sin = Math.sin(angle)

        bodies << Body.new(
          r * cos,
          r * sin,
          radial * cos - tangential * sin,
          radial * sin + tangential * cos,
          mass
        )

        enclosed_mass += mass
      end

      bodies
    end

    # A uniform disc of bodies around a central mass at rest, each moving at
    # the speed of a circular orbit around the central mass alone.
    #
    # With more than a few thousand bodies the disc far outweighs the central
    # mass, so the bodies are too slow for the gravity they feel: the disc
    # falls inwards, and bodies that pass close to the centre are thrown
    # out. This was the galaxy scenario until `galaxy` was made to hold
    # together.
    def self.collapse(
      count : Int32,
      seed : Int32 = 42,
      central_mass : Float64 = 5000.0,
      radius : Float64 = 100.0,
    )
      rng = Random.new(seed)

      bodies = [
        Body.new(0.0, 0.0, 0.0, 0.0, central_mass),
      ]

      (count - 1).times do
        r = radius * Math.sqrt(rng.rand(0.01..1.0))
        angle = rng.rand(0.0..2.0 * Math::PI)

        x = r * Math.cos(angle)
        y = r * Math.sin(angle)

        r2 = r * r + Physics::SOFTENING ** 2

        speed = Math.sqrt(
          Physics::G * central_mass * r * r /
          (r2 * Math.sqrt(r2))
        )

        speed *= rng.rand(0.95..1.05)

        vx = -Math.sin(angle) * speed
        vy = Math.cos(angle) * speed

        bodies << Body.new(
          x, y, vx, vy,
          rng.rand(0.5..2.0)
        )
      end

      bodies
    end

    # A sample from the standard normal distribution.
    private def self.normal(rng : Random) : Float64
      Math.sqrt(-2.0 * Math.log(1.0 - rng.rand)) *
        Math.cos(2.0 * Math::PI * rng.rand)
    end
  end
end
