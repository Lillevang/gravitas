module Gravitas
  class Quadtree
    LEAF_CAPACITY = 4
    MAX_DEPTH = 32
    MIN_SIZE = 1e-9

    getter x : Float64
    getter y : Float64
    getter size : Float64

    getter mass : Float64 = 0.0
    getter com_x : Float64 = 0.0
    getter com_y : Float64 = 0.0

    getter children = [] of Quadtree
    getter indices = [] of Int32

    def initialize(
      @x,
      @y,
      @size,
      bodies : Array(Body),
      indices : Array(Int32),
      depth : Int32 = 0
    )
      calculate_mass(bodies, indices)

      if indices.size <= LEAF_CAPACITY ||
         depth >= MAX_DEPTH ||
         @size <= MIN_SIZE
        @indices = indices
      else
        subdivide(bodies, indices, depth)
      end
    end

    def self.build(bodies : Array(Body)) : Quadtree
      raise ArgumentError.new("Empty universe") if bodies.empty?

      min_x = bodies.min_of(&.x)
      max_x = bodies.max_of(&.x)
      min_y = bodies.min_of(&.y)
      max_y = bodies.max_of(&.y)

      size = Math.max(max_x - min_x, max_y - min_y)
      size = Math.max(size * 1.00001, MIN_SIZE)

      indices = Array(Int32).new(bodies.size) { |i| i }

      new(min_x, min_y, size, bodies, indices)
    end

    def leaf? : Bool
      @children.empty?
    end

    def contains?(body : Body) : Bool
      body.x >= @x &&
        body.x <= @x + @size &&
        body.y >= @y &&
        body.y <= @y + @size
    end

    def node_count : Int32
      1 + @children.sum(&.node_count)
    end

    def leaf_count : Int32
      return 1 if leaf?

      @children.sum(&.leaf_count)
    end

    def depth : Int32
      return 0 if leaf?

      1 + @children.max_of(&.depth)
    end

    private def calculate_mass(bodies, indices)
      weighted_x = 0.0
      weighted_y = 0.0

      indices.each do |i|
        body = bodies[i]

        @mass += body.mass
        weighted_x += body.x * body.mass
        weighted_y += body.y * body.mass
      end

      if @mass > 0.0
        @com_x = weighted_x / @mass
        @com_y = weighted_y / @mass
      end
    end

    private def subdivide(bodies, indices, depth)
      half = @size / 2.0

      mid_x = @x + half
      mid_y = @y + half

      buckets = Array.new(4) { [] of Int32 }

      indices.each do |i|
        body = bodies[i]

        quadrant = 0
        quadrant += 1 if body.x >= mid_x
        quadrant += 2 if body.y >= mid_y

        buckets[quadrant] << i
      end

      buckets.each_with_index do |bucket, quadrant|
        next if bucket.empty?

        child_x = @x + (quadrant % 2) * half
        child_y = @y + (quadrant // 2) * half

        @children << Quadtree.new(
          child_x,
          child_y,
          half,
          bodies,
          bucket,
          depth + 1
        )
      end
    end
  end
end
