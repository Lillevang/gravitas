require "./body"
require "./physics"
require "./simulation"
require "./server"
require "./scenarios"
require "./parallel_physics"

module Gravitas
  VERSION = "0.1.0"
end

count = ENV.fetch("BODIES", "1000").to_i
workers = ENV.fetch("WORKERS", "1").to_i
algorithm = ENV.fetch("ALGORITHM", "direct")
theta = ENV.fetch("THETA", "0.5").to_f64
bodies = ARGV.includes?("--galaxy") ? Gravitas::Scenarios.galaxy(count) : Gravitas::Scenarios.random_cloud(count)

simulation = Gravitas::Simulation.new(bodies, workers: workers, algorithm: algorithm, theta: theta, chunks_per_worker: ENV.fetch("CHUNKS", "8").to_i)

puts "Algorithm: #{algorithm}"
puts "Workers: #{workers}"

if algorithm == "barnes-hut"
  puts "Theta: #{theta}"
end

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
