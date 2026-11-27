module Gravitas
  struct Body
    property x : Float64
    property y : Float64
    property vx : Float64
    property vy : Float64
    property mass : Float64

    def initialize(@x, @y, @vx, @vy, @mass)
    end
  end
end
