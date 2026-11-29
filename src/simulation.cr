require "./barnes_hut"

module Gravitas
  class Simulation
    getter bodies : Array(Body)
    getter steps : Int64 = 0

    @barnes_hut : Physics::BarnesHut?
    @accelerations : Array(Tuple(Float64, Float64))
    @parallel : Physics::Parallel?

    def initialize(@bodies : Array(Body), @dt : Float64 = 0.01, workers : Int32 = 1, algorithm : String = "direct", theta : Float64 = 0.5)
      @parallel = nil
      @barnes_hut = nil

      case algorithm
      when "direct"
        if workers > 1
          @parallel = Physics::Parallel.new(workers, ENV.fetch("CHUNKS", "8").to_i)
        end
      when "barnes-hut"
        @barnes_hut = Physics::BarnesHut.new(theta, workers, ENV.fetch("CHUNKS", "8").to_i)
      else
        raise ArgumentError.new("Unknown algorithm: #{algorithm}")
      end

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
      if barnes_hut = @barnes_hut
        barnes_hut.accelerations(@bodies)
      elsif parallel = @parallel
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
