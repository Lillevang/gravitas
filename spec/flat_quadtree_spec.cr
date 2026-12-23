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

  it "builds the same tree on several workers" do
    bodies = Gravitas::Scenarios.galaxy(20000)

    sequential = Gravitas::FlatQuadTree.build(bodies)
    root = sequential.nodes[0]

    [2, 4, 24].each do |workers|
      parallel = Gravitas::FlatQuadTree.build(
        bodies, Gravitas::Physics::Parallel.new(workers)
      )

      parallel.node_count.should eq(sequential.node_count)
      parallel.leaf_count.should eq(sequential.leaf_count)
      parallel.indices.should eq(sequential.indices)

      parallel.nodes[0].mass.should eq(root.mass)
      parallel.nodes[0].com_x.should eq(root.com_x)
      parallel.nodes[0].com_y.should eq(root.com_y)
    end
  end

  it "can be rebuilt for a different number of bodies" do
    tree = Gravitas::FlatQuadTree.new

    [1000, 5000, 10].each do |count|
      bodies = Gravitas::Scenarios.random_cloud(count)

      tree.rebuild(bodies)

      tree.indices.sort.should eq(
        Array(Int32).new(count) { |i| i }
      )
      tree.node_count.should eq(
        Gravitas::FlatQuadTree.build(bodies).node_count
      )
    end
  end
end
