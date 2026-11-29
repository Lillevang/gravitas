require "./barnes_hut"
require "./flat_barnes_hut"

module Gravitas
  class Simulation
    getter bodies : Array(Body)
    getter steps : Int64 = 0

    @barnes_hut : Physics::BarnesHut?
    @flat_barnes_hut : Physics::FlatBarnesHut?
    @parallel : Physics::Parallel?
    @accelerations : Array(Physics::Acceleration)
    @half_dt : Float64

    @kick_drift_time = Time::Span.zero
    @acceleration_time = Time::Span.zero
    @kick_time = Time::Span.zero

    def initialize(
      @bodies : Array(Body),
      @dt : Float64 = 0.01,
      workers : Int32 = 1,
      algorithm : String = "direct",
      theta : Float64 = 0.5,
      chunks_per_worker : Int32 = 8,
      @profile : Bool = false,
    )
      raise ArgumentError.new("Invalid timestep") unless @dt.finite? && @dt > 0.0
      raise ArgumentError.new("Invalid worker count") if workers < 1
      raise ArgumentError.new("Invalid chunk count") if chunks_per_worker < 1

      @half_dt = @dt / 2.0
      @parallel = nil
      @barnes_hut = nil
      @flat_barnes_hut = nil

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
      when "barnes-hut-flat"
        @flat_barnes_hut = Physics::FlatBarnesHut.new(
          theta,
          workers,
          chunks_per_worker
        )
      else
        raise ArgumentError.new("Unknown algorithm: #{algorithm}")
      end

      @accelerations = calculate_accelerations

      @barnes_hut.try &.reset_profile
      @flat_barnes_hut.try &.reset_profile
    end

    def step
      if @profile
        started = Time.instant

        kick_and_drift

        drifted = Time.instant

        @accelerations = calculate_accelerations

        calculated = Time.instant

        kick

        finished = Time.instant

        @kick_drift_time += drifted - started
        @acceleration_time += calculated - drifted
        @kick_time += finished - calculated
      else
        kick_and_drift
        @accelerations = calculate_accelerations
        kick
      end

      @steps += 1
    end

    private def calculate_accelerations
      if flat = @flat_barnes_hut
        flat.accelerations(@bodies)
      elsif barnes_hut = @barnes_hut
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

    def print_profile
      return unless @profile
      return if @steps == 0

      total = @kick_drift_time +
              @acceleration_time +
              @kick_time

      puts "\nProfile (average per step):"

      print_phase("Kick and drift", @kick_drift_time, total)

      if barnes_hut = @barnes_hut || @flat_barnes_hut
        print_phase("Tree construction", barnes_hut.build_time, total)
        print_phase("Force traversal", barnes_hut.traversal_time, total)

        overhead = @acceleration_time -
                   barnes_hut.build_time -
                   barnes_hut.traversal_time

        print_phase("Acceleration overhead", overhead, total)
      else
        print_phase("Force calculation", @acceleration_time, total)
      end

      print_phase("Final kick", @kick_time, total)

      puts "Total: #{(total.total_milliseconds / @steps).round(3)}ms"
    end

    private def print_phase(
      name : String,
      duration : Time::Span,
      total : Time::Span,
    )
      ms = duration.total_milliseconds / @steps
      percentage = duration.total_seconds / total.total_seconds * 100

      puts "#{name.ljust(24)} #{ms.round(3)}ms (#{percentage.round(2)}%)"
    end
  end
end
