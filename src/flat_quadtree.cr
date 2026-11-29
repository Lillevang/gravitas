module Gravitas
  class FlatQuadTree
    LEAF_CAPACITY = ENV.fetch("LEAF_CAPACITY", "16").to_i
    MAX_DEPTH     =   32
    MIN_SIZE      = 1e-9

    getter nodes : Array(Node)
    getter indices : Array(Int32)

    def initialize(body_count : Int32)
      @nodes = [] of Node
      @indices = Array(Int32).new(body_count)
    end

    def self.build(bodies : Array(Body)) : FlatQuadTree
      raise ArgumentError.new("Empty universe") if bodies.empty?
      raise ArgumentError.new("Invald leaf capacity") if LEAF_CAPACITY < 1

      tree = new(bodies.size)

      first = bodies.first

      min_x = max_x = first.x
      min_y = max_y = first.y

      bodies.each do |body|
        min_x = body.x if body.x < min_x
        max_x = body.x if body.x > max_x
        min_y = body.y if body.y < min_y
        max_y = body.y if body.y > max_y
      end

      size = Math.max(max_x - min_x, max_y - min_y)
      size = Math.max(size * 1.00001, MIN_SIZE)

      tree.nodes << Node.new(min_x, min_y, size)

      indices = Array(Int32).new(bodies.size) { |i| i }

      tree.populate(0, bodies, indices, 0)

      tree
    end

    protected def populate(node_index : Int32, bodies : Array(Body), indices : Array(Int32), depth : Int32)
      node = @nodes[node_index]

      if indices.size <= LEAF_CAPACITY || depth >= MAX_DEPTH || node.size <= MIN_SIZE
        node.first_body = @indices.size
        node.body_count = indices.size

        @indices.concat(indices)

        node = calculate_mass(node, bodies, indices)
      else
        node = subdivide(node, bodies, indices, depth)
        node = aggregate_mass(node)
      end

      @nodes[node_index] = node
    end

    private def subdivide(node : Node, bodies : Array(Body), indices : Array(Int32), depth : Int32) : Node
      half = node.size / 2.0

      mid_x = node.x + half
      mid_y = node.y + half

      buckets = Array.new(4) { [] of Int32 }

      indices.each do |i|
        body = bodies[i]

        quadrant = 0
        quadrant += 1 if body.x >= mid_x
        quadrant += 2 if body.y >= mid_y

        buckets[quadrant] << i
      end

      node.first_child = @nodes.size

      buckets.each_with_index do |bucket, quadrant|
        next if bucket.empty?

        x = node.x + (quadrant % 2) * half
        y = node.y + (quadrant // 2) * half

        @nodes << Node.new(x, y, half)
        node.child_count += 1
      end

      child_index = node.first_child

      buckets.each do |bucket|
        next if bucket.empty?

        populate(child_index, bodies, bucket, depth + 1)

        child_index += 1
      end

      node
    end

    private def calculate_mass(node : Node, bodies : Array(Body), indices : Array(Int32)) : Node
      weighted_x = 0.0
      weighted_y = 0.0

      indices.each do |i|
        body = bodies[i]

        node.mass += body.mass
        weighted_x += body.x * body.mass
        weighted_y += body.y * body.mass
      end

      if node.mass > 0.0
        node.com_x = weighted_x / node.mass
        node.com_y = weighted_y / node.mass
      end

      node
    end

    private def aggregate_mass(node : Node) : Node
      weighted_x = 0.0
      weighted_y = 0.0

      node.child_count.times do |i|
        child = @nodes[node.first_child + i]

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

    struct Node
      property x : Float64
      property y : Float64
      property size : Float64

      property mass : Float64 = 0.0
      property com_x : Float64 = 0.0
      property com_y : Float64 = 0.0

      property first_child : Int32 = -1
      property child_count : Int32 = 0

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

      def contains?(body : Body) : Bool
        body.x >= @x && body.x <= @x + @size && body.y >= @y && body.y <= @y + @size
      end
    end
  end
end
