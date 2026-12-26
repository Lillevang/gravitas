module Gravitas
  module Physics
    class Parallel
      getter workers : Int32
      getter chunks_per_worker : Int32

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

      # Calls the kernel once per index in 0...count and stores each result
      # at that index.
      def calculate(
        count : Int32,
        &kernel : Int32 -> Acceleration
      ) : Array(Acceleration)
        raise ArgumentError.new("Invalid count") if count < 0

        results = Array(Acceleration).new(
          count, {0.0, 0.0}
        )

        run(count) do |first, last|
          (first...last).each do |i|
            results[i] = kernel.call(i)
          end
        end

        results
      end

      # Splits 0...count into consecutive ranges and calls the block with
      # each first...last on the workers, returning once all have finished.
      # The block runs on several threads at once. `chunks` overrides the
      # number of ranges, which defaults to the chunks per worker.
      def run(
        count : Int32,
        chunks : Int32? = nil,
        &block : Int32, Int32 ->
      ) : Nil
        raise ArgumentError.new("Invalid count") if count < 0
        return if count == 0

        workers = Math.min(@workers, count)
        chunks = Math.min(
          chunks || workers.to_i64 * @chunks_per_worker,
          count
        ).to_i

        raise ArgumentError.new("Invalid chunk count") if chunks < 1

        completed = Channel(Nil | Exception).new(chunks)

        chunks.times do |chunk|
          @context.spawn do
            begin
              first = (chunk.to_i64 * count // chunks).to_i
              last = ((chunk.to_i64 + 1) * count // chunks).to_i

              block.call(first, last)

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
      end
    end
  end
end
