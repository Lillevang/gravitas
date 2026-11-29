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

    def self.galaxy(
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
  end
end
