require "./spec_helper"
require "../src/flat_barnes_hut"

describe Gravitas::Physics::FlatBarnesHut do
  it "matches the original Barnes-Hut implementation" do
    bodies = Gravitas::Scenarios.random_cloud(1000)

    original = Gravitas::Physics::BarnesHut.new(0.5)
    flat = Gravitas::Physics::FlatBarnesHut.new(0.5)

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
