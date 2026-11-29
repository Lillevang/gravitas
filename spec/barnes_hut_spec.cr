
require "spec"
require "../src/body"
require "../src/physics"
require "../src/scenarios"
require "../src/barnes_hut"

describe Gravitas::Physics::BarnesHut do
  it "handles an empty universe" do
    bodies = [] of Gravitas::Body

    actual = Gravitas::Physics::BarnesHut.new
      .accelerations(bodies)

    actual.should be_empty
  end

  it "does not introduce self-gravitation" do
    bodies = [
      Gravitas::Body.new(0.0, 0.0, 0.0, 0.0, 1.0),
    ]

    actual = Gravitas::Physics::BarnesHut.new
      .accelerations(bodies)

    actual.should eq([{0.0, 0.0}])
  end

  it "matches direct calculation with theta zero" do
    bodies = Gravitas::Scenarios.random_cloud(1000)

    expected = Gravitas::Physics.accelerations(bodies)

    actual = Gravitas::Physics::BarnesHut.new(0.0)
      .accelerations(bodies)

    actual.each_with_index do |(ax, ay), i|
      ex, ey = expected[i]

      ax.should be_close(ex, 1e-10)
      ay.should be_close(ey, 1e-10)
    end
  end

  it "approximates direct forces accurately" do
    bodies = Gravitas::Scenarios.random_cloud(1000)

    expected = Gravitas::Physics.accelerations(bodies)

    actual = Gravitas::Physics::BarnesHut.new(0.5)
      .accelerations(bodies)

    error = 0.0
    reference = 0.0

    actual.each_with_index do |(ax, ay), i|
      ex, ey = expected[i]

      error += (ax - ex) ** 2 + (ay - ey) ** 2
      reference += ex ** 2 + ey ** 2
    end

    relative_error = Math.sqrt(error / reference)

    puts "Relative RMS force error: #{relative_error * 100}%"

    relative_error.should be < 0.02
  end

  it "matches sequential Barnes-Hut exactly" do
    bodies = Gravitas::Scenarios.random_cloud(1001)

    expected = Gravitas::Physics::BarnesHut.new(0.5)
      .accelerations(bodies)

    [2, 4, 8, 12].each do |workers|
      engine = Gravitas::Physics::BarnesHut.new(
        0.5, workers, 8
      )

      engine.accelerations(bodies).should eq(expected)
    end
  end

  it "matches sequential Barnes-Hut for a galaxy" do
    bodies = Gravitas::Scenarios.galaxy(1001)

    expected = Gravitas::Physics::BarnesHut.new(0.5)
      .accelerations(bodies)

    actual = Gravitas::Physics::BarnesHut.new(0.5, 12, 16)
      .accelerations(bodies)

    actual.should eq(expected)
  end
end
