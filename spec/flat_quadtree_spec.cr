require "./spec_helper"
require "../src/flat_quadtree"

describe Gravitas::FlatQuadTree do
  it "preserves all bodies and their total mass" do
    bodies = Gravitas::Scenarios.random_cloud(1000)
    tree = Gravitas::FlatQuadTree.build(bodies)

    tree.indices.size.should eq(bodies.size)
    tree.indices.sort.should eq(
      Array(Int32).new(bodies.size) { |i| i }
    )

    tree.nodes[0].mass.should be_close(
      bodies.sum(&.mass), 1e-8
    )
  end

  it "matches the original quadtree" do
    bodies = Gravitas::Scenarios.random_cloud(10000)

    original = Gravitas::Quadtree.build(bodies)
    flat = Gravitas::FlatQuadTree.build(bodies)

    root = flat.nodes[0]

    flat.node_count.should eq(original.node_count)
    flat.leaf_count.should eq(original.leaf_count)

    root.mass.should be_close(original.mass, 1e-8)
    root.com_x.should be_close(original.com_x, 1e-8)
    root.com_y.should be_close(original.com_y, 1e-8)
  end
end
