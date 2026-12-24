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
chunks = ENV.fetch("CHUNKS", "8").to_i
steps = ENV.fetch("STEPS", "100").to_i
profile = ENV.fetch("PROFILE", "0") == "1"
bodies = if ARGV.includes?("--galaxy")
           Gravitas::Scenarios.galaxy(count)
         elsif ARGV.includes?("--collapse")
           Gravitas::Scenarios.collapse(count)
         else
           Gravitas::Scenarios.random_cloud(count)
         end

raise ArgumentError.new("Invalid body count") if count < 1
raise ArgumentError.new("Invalid step count") if steps < 1

simulation = Gravitas::Simulation.new(bodies, workers: workers, algorithm: algorithm, theta: theta, chunks_per_worker: chunks, profile: profile)

puts "Algorithm: #{algorithm}"
puts "Workers: #{workers}"
puts "Chunks per worker: #{chunks}"

if algorithm.starts_with?("barnes-hut")
  puts "Theta: #{theta}"
end

if ARGV.includes?("serve")
  Gravitas::Server.new(simulation).run
else
  elapsed = Time.measure do
    steps.times { simulation.step }
  end

  puts "Bodies: #{simulation.bodies.size}"
  puts "Steps: #{simulation.steps}"
  puts "Elapsed: #{elapsed.total_seconds.round(3)}s"
  puts "Steps/s: #{(100 / elapsed.total_seconds).round(2)}"
  simulation.print_profile if profile
end
