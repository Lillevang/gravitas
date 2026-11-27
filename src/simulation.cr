module Gravitas
  class Simulation
    getter bodies : Array(Body)
    getter steps : Int64 = 0

    @accelerations : Array(Tuple(Float64, Float64))

    def initialize(@bodies, @dt : Float64 = 0.01)
      @accelerations = Physics.accelerations(@bodies)
    end

    def step
      kick(@dt / 2)
      drift(@dt)

      @accelerations  = Physics.accelerations(@bodies)

      kick(@dt / 2)
      @steps += 1
    end

    private def kick(dt : Float64)
      @bodies.each_with_index do |body, i|
        ax, ay = @accelerations[i]

        body.vx += ax * dt
        body.vy += ay * dt

        @bodies[i] = body
      end
    end

    private def drift(dt : Float64)
      @bodies.each_with_index do |body, i|
        body.x += body.vx * dt
        body.y += body.vy * dt

        @bodies[i] = body
      end
    end
  end
end
