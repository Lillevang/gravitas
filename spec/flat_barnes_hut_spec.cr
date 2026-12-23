require "./spec_helper"
require "../src/flat_barnes_hut"

describe Gravitas::Physics::FlatBarnesHut do
  # The two implementations only agree when nothing is approximated: the
  # flat one also treats distant leaves as a single body.
  it "matches the original Barnes-Hut implementation with theta zero" do
    [1000, 6000].each do |count|
      bodies = Gravitas::Scenarios.random_cloud(count)

      original = Gravitas::Physics::BarnesHut.new(0.0)
      flat = Gravitas::Physics::FlatBarnesHut.new(0.0)

      expected = original.accelerations(bodies)
      actual = flat.accelerations(bodies)

      actual.size.should eq(expected.size)

      actual.each_with_index do |(ax, ay), i|
        ex, ey = expected[i]

        ax.should be_close(ex, 1e-10)
        ay.should be_close(ey, 1e-10)
      end
    end
  end

  it "approximates direct forces accurately" do
    bodies = Gravitas::Scenarios.random_cloud(1000)

    expected = Gravitas::Physics.accelerations(bodies)

    actual = Gravitas::Physics::FlatBarnesHut.new(0.5)
      .accelerations(bodies)

    error = 0.0
    reference = 0.0

    actual.each_with_index do |(ax, ay), i|
      ex, ey = expected[i]

      error += (ax - ex) ** 2 + (ay - ey) ** 2
      reference += ex ** 2 + ey ** 2
    end

    Math.sqrt(error / reference).should be < 0.02
  end

  it "produces identical accelerations on several workers" do
    bodies = Gravitas::Scenarios.galaxy(20000)

    expected = Gravitas::Physics::FlatBarnesHut.new(0.5)
      .accelerations(bodies)

    [2, 24].each do |workers|
      parallel = Gravitas::Physics::FlatBarnesHut.new(0.5, workers)

      # Twice, as the second call rebuilds the tree in place.
      parallel.accelerations(bodies).should eq(expected)
      parallel.accelerations(bodies).should eq(expected)
    end
  end

  it "does not introduce self-gravitation" do
    bodies = [
      Gravitas::Body.new(0.0, 0.0, 0.0, 0.0, 1.0),
    ]

    actual = Gravitas::Physics::FlatBarnesHut.new
      .accelerations(bodies)

    actual.should eq([{0.0, 0.0}])
  end
end
