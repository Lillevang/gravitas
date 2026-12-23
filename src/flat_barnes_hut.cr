require "./flat_quadtree"
require "./parallel_physics"

module Gravitas
  module Physics
    class FlatBarnesHut
      # Enough for a tree of FlatQuadTree::MAX_DEPTH (32) levels, which needs
      # at most three entries per level and one more.
      STACK_SIZE = 128

      getter theta : Float64
      getter build_time : Time::Span = Time::Span.zero
      getter traversal_time : Time::Span = Time::Span.zero

      @parallel : Parallel?
      @tree = FlatQuadTree.new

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

        tree = @tree
        tree.rebuild(bodies, @parallel)

        built = Time.instant

        results = Array(Acceleration).new(bodies.size, {0.0, 0.0})

        # Bodies are visited in tree order, so consecutive traversals follow
        # nearly the same path through the tree and find its nodes cached.
        output = results.to_unsafe

        if parallel = @parallel
          parallel.run(bodies.size) do |first, last|
            traverse_range(tree, output, first, last)
          end
        else
          traverse_range(tree, output, 0, bodies.size)
        end

        @build_time += built - started
        @traversal_time += Time.instant - built

        results
      end

      def reset_profile
        @build_time = Time::Span.zero
        @traversal_time = Time::Span.zero
      end

      # Calculates the acceleration of the particles first...last, storing
      # each at its body's index in `output`.
      private def traverse_range(
        tree : FlatQuadTree,
        output : Pointer(Acceleration),
        first : Int32,
        last : Int32,
      ) : Nil
        nodes = tree.nodes.to_unsafe
        particles = tree.particles.to_unsafe
        xs = tree.xs.to_unsafe
        ys = tree.ys.to_unsafe
        masses = tree.masses.to_unsafe

        (first...last).each do |k|
          particle = particles[k]

          output[particle.index] = traverse(
            nodes, xs, ys, masses, particle.x, particle.y
          )
        end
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

      # The acceleration at x, y. Nodes still to be visited are kept on an
      # explicit stack: a node adds at most three more than it removes, so
      # the stack cannot outgrow STACK_SIZE.
      private def traverse(
        nodes : Pointer(FlatQuadTree::Node),
        xs : Pointer(Float64),
        ys : Pointer(Float64),
        masses : Pointer(Float64),
        x : Float64,
        y : Float64,
      ) : Acceleration
        stack = uninitialized Int32[STACK_SIZE]
        pending = stack.to_unsafe

        pending[0] = 0
        depth = 1

        ax = 0.0
        ay = 0.0

        ax0 = ax1 = ax2 = ax3 = 0.0
        ay0 = ay1 = ay2 = ay3 = 0.0

        while depth > 0
          depth -= 1
          node = nodes + pending[depth]

          dx = node.value.com_x - x
          dy = node.value.com_y - y

          distance_squared = dx * dx + dy * dy

          # A distant node acts as one body at its centre of mass, whether
          # it is a leaf or not.
          if node.value.size_squared < @theta_squared * distance_squared &&
             !node.value.contains?(x, y)
            fx, fy = contribution(dx, dy, node.value.mass)

            ax += fx
            ay += fy

            next
          end

          if node.value.leaf?
            k = node.value.first_body
            last = k + node.value.body_count

            # The particle's own entry needs no special case: its distance
            # is zero, and softening keeps the factor finite, so it adds
            # exactly zero.
            #
            # Four bodies at a time, each with its own sum, which is the
            # shape the compiler can turn into vector instructions.
            while k + 4 <= last
              dx0 = xs[k] - x
              dx1 = xs[k + 1] - x
              dx2 = xs[k + 2] - x
              dx3 = xs[k + 3] - x

              dy0 = ys[k] - y
              dy1 = ys[k + 1] - y
              dy2 = ys[k + 2] - y
              dy3 = ys[k + 3] - y

              r0 = dx0 * dx0 + dy0 * dy0 + SOFTENING ** 2
              r1 = dx1 * dx1 + dy1 * dy1 + SOFTENING ** 2
              r2 = dx2 * dx2 + dy2 * dy2 + SOFTENING ** 2
              r3 = dx3 * dx3 + dy3 * dy3 + SOFTENING ** 2

              f0 = G * masses[k] / (r0 * Math.sqrt(r0))
              f1 = G * masses[k + 1] / (r1 * Math.sqrt(r1))
              f2 = G * masses[k + 2] / (r2 * Math.sqrt(r2))
              f3 = G * masses[k + 3] / (r3 * Math.sqrt(r3))

              ax0 += dx0 * f0
              ax1 += dx1 * f1
              ax2 += dx2 * f2
              ax3 += dx3 * f3

              ay0 += dy0 * f0
              ay1 += dy1 * f1
              ay2 += dy2 * f2
              ay3 += dy3 * f3

              k += 4
            end

            while k < last
              fx, fy = contribution(xs[k] - x, ys[k] - y, masses[k])

              ax += fx
              ay += fy

              k += 1
            end

            next
          end

          # Pushed in reverse, so children are visited in order.
          child = node.value.first_child + node.value.child_count

          node.value.child_count.times do
            child -= 1
            pending[depth] = child
            depth += 1
          end
        end

        {ax + ((ax0 + ax1) + (ax2 + ax3)), ay + ((ay0 + ay1) + (ay2 + ay3))}
      end
    end
  end
end
