require "./flat_quadtree"
require "./parallel_physics"

module Gravitas
  module Physics
    class FlatBarnesHut
      # Enough for a tree of FlatQuadTree::MAX_DEPTH (32) levels, which needs
      # at most three entries per level and one more.
      STACK_SIZE = 128

      # See `small`.
      SMALL_WORKERS = 8

      # The fewest bodies in a piece of traversal handed to a worker. Smaller
      # pieces cost more to hand out than they take to calculate: 10,000
      # bodies in 384 pieces on 24 workers ran at a fifth of the speed of 24
      # pieces.
      CHUNK_MINIMUM = 256

      getter theta : Float64
      getter build_time : Time::Span = Time::Span.zero
      getter traversal_time : Time::Span = Time::Span.zero

      # The workers, when there is more than one.
      getter parallel : Parallel?

      # A smaller set of workers for work that is handed out in a few short
      # pieces: building the tree, and updating the bodies afterwards. Every
      # piece handed out wakes a sleeping thread, and with many threads and
      # short pieces most of them wake up to find the work already taken.
      # At 24 workers that doubled the time it took to build the tree. Nil
      # when there is one worker, and the same as `parallel` up to
      # `SMALL_WORKERS`.
      getter small : Parallel?

      @tree = FlatQuadTree.new

      # Interaction lists that are not in use. A chunk of work borrows one,
      # so there are never more than there are workers.
      @lists = [] of InteractionList
      @lists_lock = Mutex.new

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
        @small = workers > SMALL_WORKERS ? Parallel.new(SMALL_WORKERS, 1) : @parallel
      end

      # Calculates the acceleration of every body. The result is written
      # to `results` when it is given and has the right size, which saves
      # allocating an array every timestep.
      def accelerations(
        bodies : Array(Body),
        results : Array(Acceleration)? = nil,
      ) : Array(Acceleration)
        return [] of Acceleration if bodies.empty?

        started = Time.instant

        tree = @tree
        tree.rebuild(bodies, @small)

        built = Time.instant

        unless results && results.size == bodies.size
          results = Array(Acceleration).new(bodies.size, {0.0, 0.0})
        end

        output = results.to_unsafe

        # The work is divided by node, and every leaf among the nodes
        # calculates the accelerations of its own bodies.
        if parallel = @parallel
          chunks = Math.min(
            parallel.workers * parallel.chunks_per_worker,
            bodies.size // CHUNK_MINIMUM
          ).clamp(1, nil)

          parallel.run(tree.node_count, chunks) do |first, last|
            traverse_leaves(tree, output, first, last)
          end
        else
          traverse_leaves(tree, output, 0, tree.node_count)
        end

        @build_time += built - started
        @traversal_time += Time.instant - built

        results
      end

      def reset_profile
        @build_time = Time::Span.zero
        @traversal_time = Time::Span.zero
      end

      # Calculates the acceleration of every body in the leaves among the
      # nodes first...last, storing each at its body's index in `output`.
      #
      # The tree is walked once per leaf instead of once per body. The walk
      # lists everything that acts on the leaf, and each of the leaf's bodies
      # then sums that list.
      private def traverse_leaves(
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

        list = borrow_list

        (first...last).each do |node_index|
          leaf = nodes + node_index

          next unless leaf.value.leaf?

          first_body = leaf.value.first_body
          end_body = first_body + leaf.value.body_count

          collect(list, nodes, xs, ys, masses, first_body, end_body)

          (first_body...end_body).each do |k|
            output[particles[k].index] = sum(list, xs[k], ys[k])
          end
        end

        return_list(list)
      end

      # Fills `list` with what acts on the bodies first_body...end_body of
      # one leaf: distant nodes as one body each at their centre of mass, and
      # the bodies of nearby leaves one by one.
      #
      # The opening test has to hold for every body in the leaf, so it uses
      # the rectangle around those bodies: the distance to a node is taken
      # from the nearest point of the rectangle, and a node that touches the
      # rectangle is always opened.
      #
      # Nodes still to be visited are kept on an explicit stack: a node adds
      # at most three more than it removes, so the stack cannot outgrow
      # STACK_SIZE.
      private def collect(
        list : InteractionList,
        nodes : Pointer(FlatQuadTree::Node),
        xs : Pointer(Float64),
        ys : Pointer(Float64),
        masses : Pointer(Float64),
        first_body : Int32,
        end_body : Int32,
      ) : Nil
        list.clear

        min_x = max_x = xs[first_body]
        min_y = max_y = ys[first_body]

        (first_body + 1...end_body).each do |k|
          min_x = Math.min(min_x, xs[k])
          max_x = Math.max(max_x, xs[k])
          min_y = Math.min(min_y, ys[k])
          max_y = Math.max(max_y, ys[k])
        end

        stack = uninitialized Int32[STACK_SIZE]
        pending = stack.to_unsafe

        pending[0] = 0
        depth = 1

        while depth > 0
          depth -= 1
          node = nodes + pending[depth]

          com_x = node.value.com_x
          com_y = node.value.com_y

          dx = Math.max(Math.max(min_x - com_x, com_x - max_x), 0.0)
          dy = Math.max(Math.max(min_y - com_y, com_y - max_y), 0.0)

          distance_squared = dx * dx + dy * dy

          if node.value.size_squared < @theta_squared * distance_squared &&
             !node.value.touches?(min_x, min_y, max_x, max_y)
            list.push(com_x, com_y, node.value.mass)
          elsif node.value.leaf?
            # This includes the leaf's own bodies. A body's entry for itself
            # needs no special case: its distance is zero, and softening
            # keeps the factor finite, so it adds exactly zero.
            first = node.value.first_body

            list.append(xs + first, ys + first, masses + first, node.value.body_count)
          else
            # Pushed in reverse, so children are visited in order.
            child = node.value.first_child + node.value.child_count

            node.value.child_count.times do
              child -= 1
              pending[depth] = child
              depth += 1
            end
          end
        end
      end

      # The acceleration at x, y from everything in the list.
      #
      # In two passes, because that is what the compiler can turn into
      # vector instructions. The first calculates every contribution and
      # has no sum in it, so its iterations are independent. The second
      # adds them up, which has to happen in a fixed order, and keeps four
      # sums going so the additions need not wait for each other.
      #
      # The first pass takes the difference in position in 64 bits and
      # does the rest in 32-bit floats, which makes the square root and the
      # division about twice as fast. It limits the accuracy of a force to
      # about seven digits, far finer than the opening angle allows at any
      # theta worth using, but with theta zero the result is no longer the
      # direct sum to the last digit. Positions as 32-bit floats would lose
      # more: the difference between two close bodies has few digits left.
      # The sums are kept in 64 bits.
      @[AlwaysInline]
      private def sum(list : InteractionList, x : Float64, y : Float64) : Acceleration
        xs = list.xs
        ys = list.ys
        masses = list.masses
        fx = list.fx
        fy = list.fy
        count = list.size

        softening = (SOFTENING ** 2).to_f32
        g = G.to_f32

        i = 0

        while i < count
          # Unchecked conversions: a checked one can raise, and a loop
          # that can raise is not vectorised.
          dx = (xs[i] - x).to_f32!
          dy = (ys[i] - y).to_f32!

          r2 = dx * dx + dy * dy + softening
          factor = g * masses[i] / (r2 * Math.sqrt(r2))

          fx[i] = dx * factor
          fy[i] = dy * factor

          i &+= 1
        end

        ax0 = ax1 = ax2 = ax3 = 0.0
        ay0 = ay1 = ay2 = ay3 = 0.0

        i = 0

        while i &+ 4 <= count
          px = fx + i
          py = fy + i

          ax0 += px[0]
          ax1 += px[1]
          ax2 += px[2]
          ax3 += px[3]

          ay0 += py[0]
          ay1 += py[1]
          ay2 += py[2]
          ay3 += py[3]

          i &+= 4
        end

        ax = (ax0 + ax1) + (ax2 + ax3)
        ay = (ay0 + ay1) + (ay2 + ay3)

        while i < count
          ax += fx[i]
          ay += fy[i]

          i &+= 1
        end

        {ax, ay}
      end

      private def borrow_list : InteractionList
        @lists_lock.synchronize { @lists.pop? } || InteractionList.new
      end

      private def return_list(list : InteractionList) : Nil
        @lists_lock.synchronize { @lists << list }
      end

      # Positions and masses of the point masses acting on one leaf, in
      # three arrays that grow as needed and are reused from leaf to leaf.
      # `fx` and `fy` are working space of the same length for `sum`.
      private class InteractionList
        getter xs : Pointer(Float64)
        getter ys : Pointer(Float64)
        getter masses : Pointer(Float32)
        getter fx : Pointer(Float32)
        getter fy : Pointer(Float32)
        getter size : Int32 = 0

        @capacity : Int32 = 1024

        def initialize
          @xs = Pointer(Float64).malloc(@capacity)
          @ys = Pointer(Float64).malloc(@capacity)
          @masses = Pointer(Float32).malloc(@capacity)
          @fx = Pointer(Float32).malloc(@capacity)
          @fy = Pointer(Float32).malloc(@capacity)
        end

        def clear : Nil
          @size = 0
        end

        def push(x : Float64, y : Float64, mass : Float64) : Nil
          reserve(1)

          @xs[@size] = x
          @ys[@size] = y
          @masses[@size] = mass.to_f32

          @size += 1
        end

        def append(xs : Pointer(Float64), ys : Pointer(Float64), masses : Pointer(Float64), count : Int32) : Nil
          reserve(count)

          (@xs + @size).copy_from(xs, count)
          (@ys + @size).copy_from(ys, count)

          count.times do |i|
            @masses[@size + i] = masses[i].to_f32
          end

          @size += count
        end

        private def reserve(extra : Int32) : Nil
          return if @size + extra <= @capacity

          capacity = @capacity

          while capacity < @size + extra
            capacity *= 2
          end

          @xs = @xs.realloc(capacity)
          @ys = @ys.realloc(capacity)
          @masses = @masses.realloc(capacity)
          @fx = @fx.realloc(capacity)
          @fy = @fy.realloc(capacity)
          @capacity = capacity
        end
      end
    end
  end
end
