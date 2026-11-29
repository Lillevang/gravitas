require "spec"
require "../src/body"
require "../src/physics"
require "../src/scenarios"
require "../src/quadtree"

def collect_indices(
  node : Gravitas::Quadtree
) : Array(Int32)
  return node.indices.dup if node.leaf?

  node.children.flat_map do |child|
    collect_indices(child)
  end
end

describe Gravitas::Quadtree do
  it "contains a single body" do
    bodies = [
      Gravitas::Body.new(5.0, 10.0, 0.0, 0.0, 2.0),
    ]

    tree = Gravitas::Quadtree.build(bodies)

    tree.leaf?.should be_true
    tree.mass.should eq(2.0)
    tree.com_x.should eq(5.0)
    tree.com_y.should eq(10.0)
    tree.indices.should eq([0])
    tree.contains?(bodies[0]).should be_true
  end

  it "calculates the weighted centre of mass" do
    bodies = [
      Gravitas::Body.new(0.0, 0.0, 0.0, 0.0, 1.0),
      Gravitas::Body.new(4.0, 8.0, 0.0, 0.0, 3.0),
    ]

    tree = Gravitas::Quadtree.build(bodies)

    tree.mass.should eq(4.0)
    tree.com_x.should be_close(3.0, 1e-10)
    tree.com_y.should be_close(6.0, 1e-10)
  end

  it "subdivides when capacity is exceeded" do
    bodies = Gravitas::Scenarios.random_cloud(100)

    tree = Gravitas::Quadtree.build(bodies)

    tree.leaf?.should be_false
    tree.children.size.should be > 0
    tree.children.size.should be <= 4
  end

  it "preserves total mass after subdivision" do
    bodies = Gravitas::Scenarios.random_cloud(1000)

    tree = Gravitas::Quadtree.build(bodies)

    tree.mass.should be_close(
      bodies.sum(&.mass), 1e-8
    )

    tree.children.sum(&.mass).should be_close(
      tree.mass, 1e-8
    )
  end

  it "contains all bodies within the root bounds" do
    bodies = Gravitas::Scenarios.random_cloud(1000)

    tree = Gravitas::Quadtree.build(bodies)

    bodies.all? { |body| tree.contains?(body) }
      .should be_true
  end

  it "handles overlapping bodies" do
    bodies = Array.new(100) do
      Gravitas::Body.new(
        0.0, 0.0, 0.0, 0.0, 1.0
      )
    end

    tree = Gravitas::Quadtree.build(bodies)

    tree.mass.should eq(100.0)
  end

  it "rejects an empty universe" do
    expect_raises(ArgumentError) do
      Gravitas::Quadtree.build([] of Gravitas::Body)
    end
  end

  it "stores every body exactly once" do
  bodies = Gravitas::Scenarios.random_cloud(1000)
  tree = Gravitas::Quadtree.build(bodies)

  collect_indices(tree).sort.should eq(
    (0...bodies.size).to_a
  )
end
end
