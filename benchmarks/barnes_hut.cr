require "../src/body"
require "../src/physics"
require "../src/scenarios"
require "../src/barnes_hut"

count = ENV.fetch("BODIES", "10000").to_i

bodies = if ARGV.includes?("--galaxy")
           Gravitas::Scenarios.galaxy(count)
         elsif ARGV.includes?("--collapse")
           Gravitas::Scenarios.collapse(count)
         else
           Gravitas::Scenarios.random_cloud(count)
         end

expected = [] of Gravitas::Physics::Acceleration

elapsed = Time.measure do
  expected = Gravitas::Physics.accelerations(bodies)
end

puts "Bodies: #{count}"
puts "Direct: #{elapsed.total_milliseconds.round(3)}ms"
puts

[0.0, 0.2, 0.3, 0.5, 0.7, 1.0].each do |theta|
  engine = Gravitas::Physics::BarnesHut.new(theta)

  actual = [] of Gravitas::Physics::Acceleration

  duration = Time.measure do
    actual = engine.accelerations(bodies)
  end

  error = 0.0
  reference = 0.0

  actual.each_with_index do |(ax, ay), i|
    ex, ey = expected[i]

    error += (ax - ex) ** 2 + (ay - ey) ** 2
    reference += ex ** 2 + ey ** 2
  end

  relative_error = Math.sqrt(error / reference)
  speedup = elapsed.total_seconds / duration.total_seconds

  puts "Theta:   #{theta}"
  puts "Time:    #{duration.total_milliseconds.round(3)}ms"
  puts "Speedup: #{speedup.round(2)}x"
  puts "Error:   #{(relative_error * 100).round(4)}%"
  puts
end
