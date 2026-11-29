module Gravitas
  module Physics
    class Parallel
      @context : Fiber::ExecutionContext::Parallel

      def initialize(
        @workers : Int32,
        @chunks_per_worker : Int32 = 8,
      )
        raise ArgumentError.new("Invalid worker count") if @workers < 1
        raise ArgumentError.new("Invalid chunk count") if @chunks_per_worker < 1

        @context = Fiber::ExecutionContext::Parallel.new(
          "physics",
          maximum: @workers
        )
      end

      def accelerations(bodies : Array(Body))
        calculate(bodies.size) do |i|
          Physics.acceleration(bodies, i)
        end
      end

      def calculate(
        count : Int32,
        &kernel : Int32 -> Acceleration
      ) : Array(Acceleration)
        raise ArgumentError.new("Invalid count") if count < 0
        return [] of Acceleration if count == 0

        workers = Math.min(@workers, count)
        chunks = Math.min(
          workers.to_i64 * @chunks_per_worker,
          count
        ).to_i

        results = Array(Acceleration).new(
          count, {0.0, 0.0}
        )

        completed = Channel(Nil | Exception).new(chunks)

        chunks.times do |chunk|
          @context.spawn do
            begin
              first = (chunk.to_i64 * count // chunks).to_i
              last = ((chunk.to_i64 + 1) * count // chunks).to_i

              (first...last).each do |i|
                results[i] = kernel.call(i)
              end

              completed.send(nil)
            rescue ex
              completed.send(ex)
            end
          end
        end

        @context.scale_up(workers)

        error = nil

        chunks.times do
          if result = completed.receive
            error = result
          end
        end

        raise error if error

        results
      end
    end
  end
end
