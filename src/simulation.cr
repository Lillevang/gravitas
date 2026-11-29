require "./barnes_hut"

module Gravitas
  class Simulation
    getter bodies : Array(Body)
    getter steps : Int64 = 0

    @barnes_hut : Physics::BarnesHut?
    @parallel : Physics::Parallel?
    @accelerations : Array(Physics::Acceleration)
    @half_dt : Float64

    def initialize(
      @bodies : Array(Body),
      @dt : Float64 = 0.01,
      workers : Int32 = 1,
      algorithm : String = "direct",
      theta : Float64 = 0.5,
      chunks_per_worker : Int32 = 8
    )
      raise ArgumentError.new("Invalid timestep") unless @dt.finite? && @dt > 0.0
      raise ArgumentError.new("Invalid worker count") if workers < 1
      raise ArgumentError.new("Invalid chunk count") if chunks_per_worker < 1

      @half_dt = @dt / 2.0
      @parallel = nil
      @barnes_hut = nil

      case algorithm
      when "direct"
        if workers > 1
          @parallel = Physics::Parallel.new(
            workers,
            chunks_per_worker
          )
        end
      when "barnes-hut"
        @barnes_hut = Physics::BarnesHut.new(
          theta,
          workers,
          chunks_per_worker
        )
      else
        raise ArgumentError.new("Unknown algorithm: #{algorithm}")
      end

      @accelerations = calculate_accelerations
    end

    def step
      kick_and_drift

      @accelerations = calculate_accelerations

      kick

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

    private def kick_and_drift
      @bodies.each_with_index do |body, i|
        ax, ay = @accelerations[i]

        body.vx += ax * @half_dt
        body.vy += ay * @half_dt

        body.x += body.vx * @dt
        body.y += body.vy * @dt

        @bodies[i] = body
      end
    end

    private def kick
      @bodies.each_with_index do |body, i|
        ax, ay = @accelerations[i]

        body.vx += ax * @half_dt
        body.vy += ay * @half_dt

        @bodies[i] = body
      end
    end
  end
end
