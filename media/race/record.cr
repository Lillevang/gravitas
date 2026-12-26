# Runs the galaxy and writes a square brightness image for each simulation
# step listed in the steps file, one byte per pixel, back to back.
#
#   crystal run media/race/record.cr --release -- steps.txt frames.raw

require "../../src/body"
require "../../src/physics"
require "../../src/simulation"
require "../../src/scenarios"
require "../../src/parallel_physics"

SIZE   =   360
EXTENT = 125.0 # Half the width of the view, in simulation units.
LIGHT  =    70 # Brightness one body adds to its pixel.

steps = File.read_lines(ARGV[0]).map(&.to_i)
count = ENV.fetch("BODIES", "100000").to_i

simulation = Gravitas::Simulation.new(
  Gravitas::Scenarios.galaxy(count),
  workers: ENV.fetch("WORKERS", "24").to_i,
  algorithm: "barnes-hut-flat",
  chunks_per_worker: 16
)

image = Bytes.new(SIZE * SIZE)

File.open(ARGV[1], "w") do |file|
  steps.each do |step|
    while simulation.steps < step
      simulation.step
    end

    image.fill(0_u8)

    simulation.bodies.each do |body|
      px = ((body.x + EXTENT) / (2 * EXTENT) * SIZE).floor.to_i
      py = ((body.y + EXTENT) / (2 * EXTENT) * SIZE).floor.to_i

      next unless 0 <= px < SIZE && 0 <= py < SIZE

      pixel = py * SIZE + px
      image[pixel] = Math.min(255, image[pixel].to_i + LIGHT).to_u8
    end

    file.write(image)
  end
end

puts "#{steps.size} frames, last step #{simulation.steps}"
