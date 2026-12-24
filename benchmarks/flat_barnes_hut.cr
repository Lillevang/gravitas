require "../src/body"
require "../src/physics"
require "../src/scenarios"
require "../src/flat_barnes_hut"

# Force error of the flat Barnes-Hut implementation against direct
# summation, for a range of opening angles.

count = ENV.fetch("BODIES", "10000").to_i

bodies = if ARGV.includes?("--galaxy")
           Gravitas::Scenarios.galaxy(count)
         elsif ARGV.includes?("--collapse")
           Gravitas::Scenarios.collapse(count)
         else
           Gravitas::Scenarios.random_cloud(count)
         end

expected = Gravitas::Physics.accelerations(bodies)

puts "Bodies: #{count}"
puts "Leaf capacity: #{Gravitas::FlatQuadTree::LEAF_CAPACITY}"
puts

[0.0, 0.2, 0.3, 0.5, 0.7, 1.0].each do |theta|
  engine = Gravitas::Physics::FlatBarnesHut.new(theta)

  actual = [] of Gravitas::Physics::Acceleration

  duration = Time.measure do
    actual = engine.accelerations(bodies)
  end

  error = 0.0
  reference = 0.0
  worst = 0.0

  actual.each_with_index do |(ax, ay), i|
    ex, ey = expected[i]

    difference = (ax - ex) ** 2 + (ay - ey) ** 2
    magnitude = ex ** 2 + ey ** 2

    error += difference
    reference += magnitude
    worst = Math.max(worst, Math.sqrt(difference / magnitude))
  end

  relative_error = Math.sqrt(error / reference)

  puts "Theta:     #{theta}"
  puts "Time:      #{duration.total_milliseconds.round(3)}ms"
  puts "RMS error: #{(relative_error * 100).round(4)}%"
  puts "Max error: #{(worst * 100).round(4)}%"
  puts
end
