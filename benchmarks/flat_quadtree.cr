require "../src/body"
require "../src/physics"
require "../src/scenarios"
require "../src/quadtree"
require "../src/flat_quadtree"

include Gravitas

[1_000, 10_000, 100_000, 1_000_000].each do |count|
  bodies = Scenarios.random_cloud(count)
  runs = 10

  # Warm up both implementations
  Quadtree.build(bodies)
  FlatQuadTree.build(bodies)

  original_time = Time::Span.zero
  flat_time = Time::Span.zero

  runs.times do
    original_time += Time.measure do
      Quadtree.build(bodies)
    end

    flat_time += Time.measure do
      FlatQuadTree.build(bodies)
    end
  end

  original = Quadtree.build(bodies)
  flat = FlatQuadTree.build(bodies)

  original_ms = original_time.total_milliseconds / runs
  flat_ms = flat_time.total_milliseconds / runs

  puts "\nBodies: #{count}"
  puts "Original: #{original_ms.round(3)}ms"
  puts "Flat:     #{flat_ms.round(3)}ms"
  puts "Speedup:  #{(original_ms / flat_ms).round(2)}x"
  puts "Original nodes: #{original.node_count}"
  puts "Flat nodes:     #{flat.node_count}"
  puts "Original leaves: #{original.leaf_count}"
  puts "Flat leaves:     #{flat.leaf_count}"
end
