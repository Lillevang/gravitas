require "spec"
require "../src/body"
require "../src/physics"
require "../src/parallel_physics"
require "../src/simulation"
require "../src/scenarios"

describe Gravitas::Physics::Parallel do
  it "produces identical accelerations" do
    bodies = Gravitas::Scenarios.random_cloud(101)
    expected = Gravitas::Physics.accelerations(bodies)

    [2, 4, 8].each do |workers|
      parallel = Gravitas::Physics::Parallel.new(workers)

      parallel.accelerations(bodies).should eq(expected)
    end
  end

  it "produces identical trajectories" do
    bodies = Gravitas::Scenarios.galaxy(101)

    sequential = Gravitas::Simulation.new(bodies.dup)

    parallel = Gravitas::Simulation.new(
      bodies.dup,
      workers: 4
    )

    100.times do
      sequential.step
      parallel.step
    end

    parallel.bodies.should eq(sequential.bodies)
  end
end
