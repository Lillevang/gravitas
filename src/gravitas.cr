require "./body.cr"
require "./physics.cr"
require "./simulation"
require "./server"
require "./scenarios.cr"

module Gravitas
  VERSION = "0.1.0"
end
bodies = ARGV.includes?("--galaxy") ? Gravitas::Scenarios.galaxy(1000) : Gravitas::Scenarios.random_cloud(1000)
simulation = Gravitas::Simulation.new(bodies)

if ARGV.includes?("serve")
  Gravitas::Server.new(simulation).run
else
  elapsed = Time.measure do
    100.times { simulation.step }
  end

  puts "Bodies: #{simulation.bodies.size}"
  puts "Steps: #{simulation.steps}"
  puts "Elapsed: #{elapsed.total_seconds.round(3)}s"
  puts "Steps/s: #{(100 / elapsed.total_seconds).round(2)}"
end
