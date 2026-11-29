module Gravitas
  class Simulation
    getter bodies : Array(Body)
    getter steps : Int64 = 0

    @accelerations : Array(Tuple(Float64, Float64))
    @parallel : Physics::Parallel?

    def initialize(@bodies : Array(Body), @dt : Float64 = 0.01, workers : Int32 = 1)
      @parallel = workers > 1 ? Physics::Parallel.new(workers, ENV.fetch("CHUNKS", "8").to_i) : nil
      @accelerations = calculate_accelerations
    end

    def step
      kick(@dt / 2)
      drift(@dt)

      @accelerations  = calculate_accelerations

      kick(@dt / 2)
      @steps += 1
    end

    private def calculate_accelerations
      if parallel = @parallel
        parallel.accelerations(@bodies)
      else
        Physics.accelerations(@bodies)
      end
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
