module Gravitas
  module Physics
    G = 1.0
    SOFTENING = 0.1

    def self.accelerations(bodies : Array(Body))
      accelerations = Array(Tuple(Float64, Float64)).new(
        bodies.size, {0.0, 0.0}
      )

      bodies.each_with_index do |body, i|
        ax = 0.0
        ay = 0.0

        bodies.each_with_index do |other, j|
          next if i == j

          dx = other.x - body.x
          dy = other.y - body.y

          r2 = dx * dx + dy * dy + SOFTENING ** 2
          factor = G * other.mass / (r2 * Math.sqrt(r2))

          ax += dx * factor
          ay += dy * factor
        end

        accelerations[i] = {ax, ay}
      end

      accelerations
    end
  end
end
