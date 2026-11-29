require "./flat_quadtree"
require "./parallel_physics"

module Gravitas
  module Physics
    class FlatBarnesHut
      getter theta : Float64
      getter build_time : Time::Span = Time::Span.zero
      getter traversal_time : Time::Span = Time::Span.zero

      @parallel : Parallel?

      def initialize(
        @theta : Float64 = 0.5,
        workers : Int32 = 1,
        chunks_per_worker : Int32 = 8,
      )
        raise ArgumentError.new("Invalid theta") unless @theta.finite? && @theta >= 0.0
        raise ArgumentError.new("Invalid worker count") if workers < 1
        raise ArgumentError.new("Invalid chunk count") if chunks_per_worker < 1

        @theta_squared = @theta * @theta

        @parallel = workers > 1 ? Parallel.new(workers, chunks_per_worker) : nil
      end

      def accelerations(bodies : Array(Body)) : Array(Acceleration)
        return [] of Acceleration if bodies.empty?

        started = Time.instant
        tree = FlatQuadTree.build(bodies)
        built = Time.instant

        results = if parallel = @parallel
                    parallel.calculate(bodies.size) do |i|
                      acceleration(tree, bodies, i)
                    end
                  else
                    Array(Acceleration).new(bodies.size) do |i|
                      acceleration(tree, bodies, i)
                    end
                  end

        @build_time += built - started
        @traversal_time += Time.instant - built

        results
      end

      def reset_profile
        @build_time = Time::Span.zero
        @traversal_time = Time::Span.zero
      end

      def acceleration(
        tree : FlatQuadTree,
        bodies : Array(Body),
        index : Int32,
      ) : Acceleration
        traverse(tree, 0, bodies, bodies[index], index)
      end

      private def contribution(
        dx : Float64,
        dy : Float64,
        mass : Float64,
      ) : Acceleration
        r2 = dx * dx + dy * dy + SOFTENING ** 2
        factor = G * mass / (r2 * Math.sqrt(r2))

        {dx * factor, dy * factor}
      end

      private def traverse(
        tree : FlatQuadTree,
        node_index : Int32,
        bodies : Array(Body),
        body : Body,
        index : Int32,
      ) : Acceleration
        node = tree.nodes[node_index]

        ax = 0.0
        ay = 0.0

        if node.leaf?
          node.body_count.times do |offset|
            i = tree.indices[node.first_body + offset]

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

        if node.size_squared < @theta_squared * distance_squared &&
           !node.contains?(body)
          return contribution(dx, dy, node.mass)
        end

        node.child_count.times do |offset|
          fx, fy = traverse(
            tree,
            node.first_child + offset,
            bodies,
            body,
            index
          )

          ax += fx
          ay += fy
        end

        {ax, ay}
      end
    end
  end
end
