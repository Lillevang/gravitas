require "../src/body"
require "../src/physics"
require "../src/scenarios"
require "../src/quadtree"

[1000, 10000, 100000, 1000000].each do |count|
  bodies = Gravitas::Scenarios.random_cloud(count)
  tree = Gravitas::Quadtree.build(bodies)

  elapsed = Time.measure do
    10.times do
      Gravitas::Quadtree.build(bodies)
    end
  end

  puts "Bodies:      #{count}"
  puts "Nodes:       #{tree.node_count}"
  puts "Leaves:      #{tree.leaf_count}"
  puts "Depth:       #{tree.depth}"
  puts "Build time:  #{(elapsed.total_milliseconds / 10).round(3)}ms"
  puts
end
