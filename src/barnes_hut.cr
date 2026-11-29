require "./quadtree"
require "./parallel_physics"

module Gravitas
  module Physics
    class BarnesHut
      getter theta : Float64

      @parallel : Parallel?

      def initialize(@theta : Float64 = 0.5, workers : Int32 = 1, chunks_per_worker : Int32 = 8)
        raise ArgumentError.new("Invalid theta") unless @theta.finite? && @theta >= 0.0

        @theta_squared = @theta * @theta
        @parallel = workers > 1 ? Parallel.new(workers, chunks_per_worker) : nil
      end

      def accelerations(bodies : Array(Body)) : Array(Acceleration)
        return [] of Acceleration if bodies.empty?

        tree = Quadtree.build(bodies)
        if parallel = @parallel
          parallel.calculate(bodies.size) do |i|
            acceleration(tree, bodies, i)
          end
        else
          Array(Acceleration).new(bodies.size) do |i|
            acceleration(tree, bodies, i)
          end
        end
      end

      def acceleration(
        node : Quadtree,
        bodies : Array(Body),
        index : Int32
      ) : Acceleration
        body = bodies[index]

        ax = 0.0
        ay = 0.0

        if node.leaf?
          node.indices.each do |i|
            next if i == index

            other = bodies[i]

            fx, fy = contribution(
              other.x - body.x,
              other.y - body.y,
              other.mass
            )

            ax += fx
            ay += fy
          end

          return {ax, ay}
        end

        dx = node.com_x - body.x
        dy = node.com_y - body.y

        distance_squared = dx * dx + dy * dy

        if !node.contains?(body) &&
           node.size * node.size < @theta_squared * distance_squared
          return contribution(dx, dy, node.mass)
        end

        node.children.each do |child|
          fx, fy = acceleration(child, bodies, index)

          ax += fx
          ay += fy
        end

        {ax, ay}
      end

      private def contribution(
        dx : Float64,
        dy : Float64,
        mass : Float64
      ) : Acceleration
        r2 = dx * dx + dy * dy + SOFTENING ** 2
        factor = G * mass / (r2 * Math.sqrt(r2))

        {dx * factor, dy * factor}
      end
    end
  end
end
