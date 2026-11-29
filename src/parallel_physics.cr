module Gravitas
  module Physics
    class Parallel
      @context : Fiber::ExecutionContext::Parallel

      def initialize(@workers : Int32, @chunks_per_worker : Int32 = 8)
        raise ArgumentError.new("Invalid worker count") if @workers < 1
        raise ArgumentError.new("Invalid chunk count") if @chunks_per_worker < 1

        @context = Fiber::ExecutionContext::Parallel.new(
          "physics",
          maximum: @workers
        )
      end

      def accelerations(bodies : Array(Body))
        return [] of Acceleration if bodies.empty?

        count = bodies.size
        workers = Math.min(@workers, count)
        chunks = Math.min(workers * @chunks_per_worker, count)

        completed = Channel(
          Tuple(Int32, Array(Acceleration)) | Exception
        ).new(chunks)

        chunks.times do |chunk|
          @context.spawn do
            begin
              first = chunk * count // chunks
              last = (chunk + 1) * count // chunks

              results = Array(Acceleration).new(last - first) do |i|
                Physics.acceleration(bodies, first + i)
              end

              completed.send({first, results})
            rescue ex
              completed.send(ex)
            end
          end
        end

        @context.scale_up(workers)

        results = Array(Acceleration).new(count, {0.0, 0.0})
        error = nil

        chunks.times do
          case result = completed.receive
          when Exception
            error = result
          else
            first, values = result

            values.each_with_index do |value, i|
              results[first + i] = value
            end
          end
        end

        raise error if error

        results
      end
    end
  end
end
