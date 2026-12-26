require "./parallel_physics"

module Gravitas
  # A quadtree stored as a contiguous array of nodes. Building it also
  # produces `particles`: the position and mass of every body, sorted into
  # tree order so that each leaf owns a contiguous range of them.
  #
  # A tree can be rebuilt in place, which reuses its buffers between
  # timesteps.
  class FlatQuadTree
    LEAF_CAPACITY = ENV.fetch("LEAF_CAPACITY", "16").to_i
    MAX_DEPTH     =   32
    MIN_SIZE      = 1e-9

    # With at least this many bodies the top of the tree is built in one
    # pass and its subtrees are handed to the workers.
    BUCKET_MINIMUM = 4096

    # A pass over the bodies is only divided between the workers in parts
    # of at least this many bodies.
    SLICE_MINIMUM = 8192

    # And into at most this many parts. With 100,000 bodies and 24 workers,
    # 24 parts made construction slower than one thread did, and 8 was the
    # fastest; with 12 workers, 12 parts were slightly faster than 8.
    SLICE_MAXIMUM = 8

    # The top levels are built in one pass by sorting the bodies into the
    # cells of a grid that many quadtree levels deep.
    BUCKET_LEVELS =  3
    BUCKETS       = 64 # 4 ** BUCKET_LEVELS
    GRID_SIZE     =  8 # 2 ** BUCKET_LEVELS

    # The key of the grid cell at each row and column: the bits of the two
    # interleaved, which is the cell's quadrant at each level in turn.
    QUADRANT_PATHS = StaticArray(UInt8, 64).new do |cell|
      row = cell // 8
      column = cell % 8
      key = 0

      3.times do |bit|
        key |= column.bit(bit) << (2 * bit)
        key |= row.bit(bit) << (2 * bit + 1)
      end

      key.to_u8
    end

    # A subtree handed to a worker holds at most one worker's share of the
    # bodies; a larger grid cell is split further first. Smaller subtrees
    # balance better, but measured slower, as splitting is single-threaded.
    SUBTREES_PER_WORKER = 1

    getter nodes : Array(Node)
    getter body_count : Int32 = 0

    @particles : Pointer(Particle) = Pointer(Particle).null
    @scratch : Pointer(Particle) = Pointer(Particle).null
    @xs : Pointer(Float64) = Pointer(Float64).null
    @ys : Pointer(Float64) = Pointer(Float64).null
    @masses : Pointer(Float64) = Pointer(Float64).null
    @keys : Pointer(UInt8) = Pointer(UInt8).null
    @capacity : Int32 = 0

    # Grid cell c holds the particles @bucket_bounds[c]...@bucket_bounds[c + 1].
    @bucket_bounds = StaticArray(Int32, 65).new(0)

    @tasks = [] of Task
    @subtrees = [] of Array(Node)
    @split_nodes = [] of Int32

    def initialize
      @nodes = [] of Node
    end

    def self.build(bodies : Array(Body), parallel : Physics::Parallel? = nil) : FlatQuadTree
      tree = new
      tree.rebuild(bodies, parallel)
      tree
    end

    # The bodies in tree order.
    def particles : Slice(Particle)
      Slice.new(@particles, @body_count, read_only: true)
    end

    # The x coordinates of the bodies in tree order, as leaves read them.
    def xs : Slice(Float64)
      Slice.new(@xs, @body_count, read_only: true)
    end

    def ys : Slice(Float64)
      Slice.new(@ys, @body_count, read_only: true)
    end

    def masses : Slice(Float64)
      Slice.new(@masses, @body_count, read_only: true)
    end

    # Body indices in tree order.
    def indices : Array(Int32)
      Array(Int32).new(@body_count) { |k| @particles[k].index }
    end

    def rebuild(bodies : Array(Body), parallel : Physics::Parallel? = nil) : Nil
      raise ArgumentError.new("Empty universe") if bodies.empty?
      raise ArgumentError.new("Invald leaf capacity") if LEAF_CAPACITY < 1

      count = bodies.size
      reserve(count)
      @body_count = count

      min_x, min_y, max_x, max_y = extent(bodies, parallel)

      size = Math.max(max_x - min_x, max_y - min_y)
      size = Math.max(size * 1.00001, MIN_SIZE)

      @nodes.clear
      @nodes << Node.new(min_x, min_y, size)

      # The grid must not reach cells of the minimum size, which are leaves
      # however many bodies they hold.
      if count >= BUCKET_MINIMUM && size > MIN_SIZE * 2 ** (BUCKET_LEVELS + 1)
        populate_bucketed(bodies, parallel)
      else
        particles = @particles

        bodies.each_with_index do |body, i|
          particles[i] = Particle.new(body.x, body.y, body.mass, i)
        end

        populate(@nodes, 0, 0, count, 0)
      end
    end

    # The smallest and largest coordinates among the bodies.
    private def extent(bodies : Array(Body), parallel : Physics::Parallel?) : {Float64, Float64, Float64, Float64}
      slices = slice_count(bodies.size, parallel)
      source = bodies.to_unsafe

      # Four values per slice: its own smallest and largest coordinates.
      extents = Pointer(Float64).malloc(slices * 4)

      each_slice(bodies.size, slices, parallel) do |slice, first, last|
        min_x = max_x = source[first].x
        min_y = max_y = source[first].y

        (first + 1...last).each do |i|
          body = source[i]

          min_x = body.x if body.x < min_x
          max_x = body.x if body.x > max_x
          min_y = body.y if body.y < min_y
          max_y = body.y if body.y > max_y
        end

        extents[slice * 4] = min_x
        extents[slice * 4 + 1] = min_y
        extents[slice * 4 + 2] = max_x
        extents[slice * 4 + 3] = max_y
      end

      min_x = extents[0]
      min_y = extents[1]
      max_x = extents[2]
      max_y = extents[3]

      (1...slices).each do |slice|
        min_x = Math.min(min_x, extents[slice * 4])
        min_y = Math.min(min_y, extents[slice * 4 + 1])
        max_x = Math.max(max_x, extents[slice * 4 + 2])
        max_y = Math.max(max_y, extents[slice * 4 + 3])
      end

      {min_x, min_y, max_x, max_y}
    end

    # How many parts to divide a pass over `count` bodies into: one per
    # worker, within the limits above.
    private def slice_count(count : Int32, parallel : Physics::Parallel?) : Int32
      return 1 unless parallel

      Math.min(Math.min(parallel.workers, SLICE_MAXIMUM), count // SLICE_MINIMUM).clamp(1, nil)
    end

    # Divides 0...count into `slices` consecutive parts and calls the block
    # with the number of each part and its first...last, on the workers when
    # there is more than one part. The block then runs on several threads at
    # once.
    private def each_slice(count : Int32, slices : Int32, parallel : Physics::Parallel?, &block : Int32, Int32, Int32 ->) : Nil
      bounds = ->(slice : Int32) { (slice.to_i64 * count // slices).to_i }

      if parallel && slices > 1
        parallel.run(slices, slices) do |first, last|
          (first...last).each do |slice|
            block.call(slice, bounds.call(slice), bounds.call(slice + 1))
          end
        end
      else
        slices.times do |slice|
          block.call(slice, bounds.call(slice), bounds.call(slice + 1))
        end
      end
    end

    private def reserve(count : Int32) : Nil
      return if count <= @capacity

      @particles = Pointer(Particle).malloc(count)
      @scratch = Pointer(Particle).malloc(count)
      @xs = Pointer(Float64).malloc(count)
      @ys = Pointer(Float64).malloc(count)
      @masses = Pointer(Float64).malloc(count)
      @keys = Pointer(UInt8).malloc(count)
      @capacity = count
    end

    # Builds the subtree below `nodes[node_index]`, which holds the particles
    # in first...last. Child indices are relative to `nodes`.
    private def populate(nodes : Array(Node), node_index : Int32, first : Int32, last : Int32, depth : Int32) : Nil
      node = nodes[node_index]

      if leaf?(node, last - first, depth)
        node = make_leaf(node, first, last)
      else
        bounds = partition(node, first, last)
        node = add_children(nodes, node, bounds)

        each_child(node, bounds) do |child, child_first, child_last|
          populate(nodes, child, child_first, child_last, depth + 1)
        end

        node = aggregate_mass(nodes, node)
      end

      nodes[node_index] = node
    end

    # Sorts the bodies into the grid cells in one pass, which gives the top
    # levels of the tree without partitioning once per level. The subtrees
    # below are built on the workers, each into its own node array, and then
    # appended to the shared node array.
    private def populate_bucketed(bodies : Array(Body), parallel : Physics::Parallel?) : Nil
      sort_into_buckets(bodies, parallel)

      @tasks.clear
      @split_nodes.clear

      workers = parallel ? parallel.workers : 1

      threshold = Math.max(
        @body_count // (workers * SUBTREES_PER_WORKER),
        LEAF_CAPACITY
      )

      place(0, 0, 0, threshold)

      while @subtrees.size < @tasks.size
        @subtrees << [] of Node
      end

      if parallel && workers > 1
        parallel.run(@tasks.size, @tasks.size) do |first, last|
          (first...last).each { |t| build_subtree(t) }
        end
      else
        @tasks.size.times { |t| build_subtree(t) }
      end

      @tasks.each_with_index do |task, t|
        subtree = @subtrees[t]

        # The subtree's root already has a slot; the rest is appended.
        offset = @nodes.size - 1

        subtree.each_with_index do |node, i|
          node.first_child += offset unless node.leaf?

          if i == 0
            @nodes[task.node] = node
          else
            @nodes << node
          end
        end
      end

      # Parents were split before their children, so the reverse order
      # visits every child before its parent.
      @split_nodes.reverse_each do |i|
        @nodes[i] = aggregate_mass(@nodes, @nodes[i])
      end
    end

    private def build_subtree(t : Int32) : Nil
      task = @tasks[t]
      subtree = @subtrees[t]

      subtree.clear
      subtree << @nodes[task.node]

      populate(subtree, 0, task.first, task.last, task.depth)
    end

    # Fills the particle array with the bodies sorted by grid cell, keeping
    # their order within each cell. A cell's key is the path of quadrants
    # that leads to it, so a body lands in the cell the level-by-level build
    # would put it in.
    private def sort_into_buckets(bodies : Array(Body), parallel : Physics::Parallel?) : Nil
      root = @nodes[0]
      keys = @keys
      particles = @particles
      source = bodies.to_unsafe

      # Where each column and row of the grid starts, found with the same
      # additions as `add_children`, so they are the very coordinates the
      # nodes at that depth get.
      columns = Pointer(Float64).malloc(GRID_SIZE)
      rows = Pointer(Float64).malloc(GRID_SIZE)

      GRID_SIZE.times do |cell|
        x = root.x
        y = root.y
        half = root.size

        BUCKET_LEVELS.times do |level|
          half /= 2.0

          if cell.bit(BUCKET_LEVELS - 1 - level) == 1
            x += half
            y += half
          end
        end

        columns[cell] = x
        rows[cell] = y
      end

      # Both passes are divided into slices of consecutive bodies. Each
      # slice counts its own bodies per cell, and is then given its own
      # range within every cell, after the slices before it, so the bodies
      # of a cell stay in their original order.
      slices = slice_count(bodies.size, parallel)
      slice_counts = Pointer(Int32).malloc(slices * BUCKETS)

      each_slice(bodies.size, slices, parallel) do |slice, first, last|
        counts = StaticArray(Int32, BUCKETS).new(0)

        (first...last).each do |i|
          body = source[i]

          # Descending the tree is a binary search for the body's column
          # and row. Counting the starts at or below the body finds the
          # same cell without branches, which would be mispredicted half
          # the time.
          column = 0
          row = 0

          (1...GRID_SIZE).each do |cell|
            column += (body.x >= columns[cell]).to_unsafe
            row += (body.y >= rows[cell]).to_unsafe
          end

          key = QUADRANT_PATHS.to_unsafe[row * GRID_SIZE + column]

          keys[i] = key
          counts.to_unsafe[key] += 1
        end

        (slice_counts + slice * BUCKETS).copy_from(counts.to_unsafe, BUCKETS)
      end

      bounds = uninitialized Int32[65]
      bounds[0] = 0

      # Turns each slice's count for a cell into where that slice starts
      # writing in the cell.
      BUCKETS.times do |cell|
        position = bounds[cell]

        slices.times do |slice|
          size = slice_counts[slice * BUCKETS + cell]

          slice_counts[slice * BUCKETS + cell] = position
          position += size
        end

        bounds[cell + 1] = position
      end

      @bucket_bounds = bounds

      each_slice(bodies.size, slices, parallel) do |slice, first, last|
        cursors = uninitialized Int32[BUCKETS]
        cursors.to_unsafe.copy_from(slice_counts + slice * BUCKETS, BUCKETS)

        (first...last).each do |i|
          body = source[i]
          key = keys[i]

          particles[cursors.to_unsafe[key]] = Particle.new(body.x, body.y, body.mass, i)
          cursors.to_unsafe[key] += 1
        end
      end
    end

    # Creates the node at `level` whose grid cells start with the quadrant
    # path `prefix`, and the top of the tree below it.
    private def place(node_index : Int32, level : Int32, prefix : Int32, threshold : Int32) : Nil
      cells = 4 ** (BUCKET_LEVELS - level)

      first = @bucket_bounds[prefix * cells]
      last = @bucket_bounds[(prefix + 1) * cells]

      node = @nodes[node_index]

      if leaf?(node, last - first, level)
        restore_order(first, last)

        @nodes[node_index] = make_leaf(node, first, last)
      elsif level == BUCKET_LEVELS
        split(node_index, first, last, level, threshold)
      else
        bounds = uninitialized Int32[5]

        5.times do |quadrant|
          bounds[quadrant] = @bucket_bounds[(prefix * 4 + quadrant) * (cells // 4)]
        end

        node = add_children(@nodes, node, bounds)

        @nodes[node_index] = node
        @split_nodes << node_index

        child = node.first_child

        4.times do |quadrant|
          next if bounds[quadrant] == bounds[quadrant + 1]

          place(child, level + 1, prefix * 4 + quadrant, threshold)

          child += 1
        end
      end
    end

    # A leaf above the grid's depth holds its particles sorted by cell.
    # Sorting them by body index gives the order `partition` leaves them
    # in, so the leaf sums its mass in the same order either way.
    private def restore_order(first : Int32, last : Int32) : Nil
      particles = @particles

      (first + 1...last).each do |k|
        particle = particles[k]
        slot = k

        while slot > first && particles[slot - 1].index > particle.index
          particles[slot] = particles[slot - 1]
          slot -= 1
        end

        particles[slot] = particle
      end
    end

    private def split(node_index : Int32, first : Int32, last : Int32, depth : Int32, threshold : Int32) : Nil
      node = @nodes[node_index]
      count = last - first

      if leaf?(node, count, depth)
        @nodes[node_index] = make_leaf(node, first, last)
      elsif count <= threshold
        @tasks << Task.new(node_index, first, last, depth)
      else
        bounds = partition(node, first, last)
        node = add_children(@nodes, node, bounds)

        @nodes[node_index] = node
        @split_nodes << node_index

        each_child(node, bounds) do |child, child_first, child_last|
          split(child, child_first, child_last, depth + 1, threshold)
        end
      end
    end

    private def leaf?(node : Node, count : Int32, depth : Int32) : Bool
      count <= LEAF_CAPACITY || depth >= MAX_DEPTH || node.size <= MIN_SIZE
    end

    private def make_leaf(node : Node, first : Int32, last : Int32) : Node
      node.first_body = first
      node.body_count = last - first

      calculate_mass(node, first, last)
    end

    # Sorts the particles in first...last by quadrant, keeping their order
    # within each quadrant. Quadrant q then holds bounds[q]...bounds[q + 1].
    private def partition(node : Node, first : Int32, last : Int32) : StaticArray(Int32, 5)
      particles = @particles
      scratch = @scratch

      half = node.size / 2.0

      mid_x = node.x + half
      mid_y = node.y + half

      counts = StaticArray(Int32, 4).new(0)

      (first...last).each do |k|
        particle = particles[k]

        quadrant = 0
        quadrant += 1 if particle.x >= mid_x
        quadrant += 2 if particle.y >= mid_y

        counts.to_unsafe[quadrant] += 1
      end

      bounds = StaticArray(Int32, 5).new(first)

      4.times do |quadrant|
        bounds[quadrant + 1] = bounds[quadrant] + counts[quadrant]
      end

      cursors = bounds

      (first...last).each do |k|
        particle = particles[k]

        quadrant = 0
        quadrant += 1 if particle.x >= mid_x
        quadrant += 2 if particle.y >= mid_y

        scratch[cursors.to_unsafe[quadrant]] = particle
        cursors.to_unsafe[quadrant] += 1
      end

      (particles + first).copy_from(scratch + first, last - first)

      bounds
    end

    private def add_children(nodes : Array(Node), node : Node, bounds : StaticArray(Int32, 5)) : Node
      half = node.size / 2.0

      node.first_child = nodes.size

      4.times do |quadrant|
        next if bounds[quadrant] == bounds[quadrant + 1]

        x = node.x + (quadrant % 2) * half
        y = node.y + (quadrant // 2) * half

        nodes << Node.new(x, y, half)
        node.child_count += 1
      end

      node
    end

    private def each_child(node : Node, bounds : StaticArray(Int32, 5), &) : Nil
      child = node.first_child

      4.times do |quadrant|
        next if bounds[quadrant] == bounds[quadrant + 1]

        yield child, bounds[quadrant], bounds[quadrant + 1]

        child += 1
      end
    end

    # Also copies the leaf's particles into the coordinate and mass arrays,
    # as their order is final once they are in a leaf.
    private def calculate_mass(node : Node, first : Int32, last : Int32) : Node
      particles = @particles
      xs = @xs
      ys = @ys
      masses = @masses

      weighted_x = 0.0
      weighted_y = 0.0

      (first...last).each do |k|
        particle = particles[k]

        xs[k] = particle.x
        ys[k] = particle.y
        masses[k] = particle.mass

        node.mass += particle.mass
        weighted_x += particle.x * particle.mass
        weighted_y += particle.y * particle.mass
      end

      if node.mass > 0.0
        node.com_x = weighted_x / node.mass
        node.com_y = weighted_y / node.mass
      end

      node
    end

    private def aggregate_mass(nodes : Array(Node), node : Node) : Node
      weighted_x = 0.0
      weighted_y = 0.0

      node.child_count.times do |i|
        child = nodes[node.first_child + i]

        node.mass += child.mass

        weighted_x += child.com_x * child.mass
        weighted_y += child.com_y * child.mass
      end

      if node.mass > 0.0
        node.com_x = weighted_x / node.mass
        node.com_y = weighted_y / node.mass
      end

      node
    end

    def node_count : Int32
      @nodes.size
    end

    def leaf_count : Int32
      @nodes.count(&.leaf?)
    end

    # A subtree left for a worker to build: the particles first...last
    # below the node at index `node`.
    private record Task, node : Int32, first : Int32, last : Int32, depth : Int32

    # What traversal needs to know about a body, plus the body's index.
    struct Particle
      getter x : Float64
      getter y : Float64
      getter mass : Float64
      getter index : Int32

      def initialize(@x, @y, @mass, @index)
      end
    end

    struct Node
      property x : Float64
      property y : Float64
      property size : Float64

      property mass : Float64 = 0.0
      property com_x : Float64 = 0.0
      property com_y : Float64 = 0.0

      property first_child : Int32 = -1
      property child_count : Int32 = 0

      # Leaves only: the range of particles the leaf holds.
      property first_body : Int32 = 0
      property body_count : Int32 = 0

      def initialize(@x, @y, @size)
      end

      def leaf? : Bool
        @child_count == 0
      end

      def size_squared : Float64
        @size * @size
      end

      # Whether the node's square and the given rectangle share a point.
      def touches?(min_x : Float64, min_y : Float64, max_x : Float64, max_y : Float64) : Bool
        max_x >= @x && min_x <= @x + @size && max_y >= @y && min_y <= @y + @size
      end
    end
  end
end
