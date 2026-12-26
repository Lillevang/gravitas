require "http/server"

module Gravitas
  # Serves the page and the positions of the bodies.
  #
  # The simulation runs on a thread of its own, as fast as it can, for as
  # long as a page keeps asking for positions. A request gets the positions
  # as they are after the timestep in progress, so the page's frame rate
  # does not hold the simulation back.
  class Server
    # The simulation stops when nobody has asked for this long, so a paused
    # or closed page does not leave it running.
    IDLE_AFTER = 500.milliseconds

    private record Frame, step : Int64, positions : Slice(Float32)

    @masses : Slice(Float32)
    @requests = Channel(Channel(Frame)).new(64)

    def initialize(@simulation : Simulation)
      bodies = @simulation.bodies

      @masses = Slice(Float32).new(bodies.size) { |i| bodies[i].mass.to_f32 }
    end

    def run(port = 8080)
      Fiber::ExecutionContext::Isolated.new("simulation") { simulate }

      server = HTTP::Server.new do |context|
        case context.request.path
        when "/"
          context.response.content_type = "text/html"
          context.response.print File.read("public/index.html")
        when "/masses"
          send(context, @masses)
        when "/positions"
          reply = Channel(Frame).new(1)

          @requests.send(reply)
          frame = reply.receive

          context.response.headers["X-Step"] = frame.step.to_s
          send(context, frame.positions)
        else
          context.response.status_code = 404
        end
      end

      address = server.bind_tcp("127.0.0.1", port)
      puts "Gravitas running at http://#{address}"
      server.listen
    end

    # Only this method touches the simulation once the server is running.
    private def simulate : Nil
      loop do
        # Nothing happens until a page asks for positions.
        answer(@requests.receive)
        asked = Time.instant

        while Time.instant - asked < IDLE_AFTER
          @simulation.step

          while reply = waiting_request
            answer(reply)
            asked = Time.instant
          end
        end
      end
    end

    private def waiting_request : Channel(Frame)?
      select
      when reply = @requests.receive
        reply
      else
        nil
      end
    end

    private def answer(reply : Channel(Frame)) : Nil
      bodies = @simulation.bodies

      positions = Slice(Float32).new(bodies.size * 2) do |i|
        body = bodies.unsafe_fetch(i // 2)
        (i.even? ? body.x : body.y).to_f32
      end

      reply.send(Frame.new(@simulation.steps, positions))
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
