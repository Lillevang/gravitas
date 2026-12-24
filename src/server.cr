require "http/server"

module Gravitas
  class Server
    @mutex = Mutex.new
    @steps_per_frame : Int32

    def initialize(@simulation : Simulation)
      @steps_per_frame = ENV.fetch("STEPS_PER_FRAME", "1").to_i
    end

    def run(port = 8080)
      server = HTTP::Server.new do |context|
        case context.request.path
        when "/"
          context.response.content_type = "text/html"
          context.response.print File.read("public/index.html")
        when "/masses"
          masses = @mutex.synchronize do
            floats(@simulation.bodies.size) { |i| @simulation.bodies[i].mass }
          end

          send(context, masses)
        when "/step"
          steps = 0_i64

          positions = @mutex.synchronize do
            @steps_per_frame.times { @simulation.step }

            steps = @simulation.steps
            bodies = @simulation.bodies

            floats(bodies.size * 2) do |i|
              body = bodies[i // 2]
              i.even? ? body.x : body.y
            end
          end

          context.response.headers["X-Step"] = steps.to_s
          send(context, positions)
        else
          context.response.status_code = 404
        end
      end

      address = server.bind_tcp("127.0.0.1", port)
      puts "Gravitas running at http://#{address}"
      server.listen
    end

    private def floats(count : Int32, & : Int32 -> Float64) : Slice(Float32)
      Slice(Float32).new(count) { |i| (yield i).to_f32 }
    end

    # Sends the floats as raw bytes in the byte order of this machine, which
    # is also what a Float32Array in a browser on this machine reads. JSON
    # for 100,000 bodies was 5.8 MB and took longer to write than the
    # timestep took to calculate.
    private def send(context : HTTP::Server::Context, values : Slice(Float32)) : Nil
      context.response.content_type = "application/octet-stream"
      context.response.content_length = values.bytesize
      context.response.write(values.to_unsafe_bytes)
    end
  end
end
