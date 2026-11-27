require "http/server"
require "json"

module Gravitas
  class Server
    def initialize(@simulation : Simulation)
    end

    def run(port = 8080)
      server = HTTP::Server.new do |context|
        case context.request.path
        when "/"
          context.response.content_type = "text/html"
          context.response.print File.read("public/index.html")
        when "/step"
          10.times { @simulation.step }
          context.response.content_type = "application/json"
          context.response.print(
            @simulation.bodies.map do |body|
              [body.x, body.y, body.mass]
            end.to_json
          )
        else
          context.response.status_code = 404
        end
      end

      address = server.bind_tcp("127.0.0.1", port)
      puts "Gravitas running at http://#{address}"
      server.listen
    end
  end
end
