require "spec"
require "../src/body"
require "../src/physics"
require "../src/simulation"
require "../src/parallel_physics"

describe Gravitas::Simulation do
  it "updates positions according to velocity" do
    bodies = [
      Gravitas::Body.new(0.0, 0.0, 1.0, 2.0, 1.0),
    ]

    simulation = Gravitas::Simulation.new(bodies, 0.1)
    simulation.step

    body = simulation.bodies[0]

    body.x.should be_close(0.1, 1e-10)
    body.y.should be_close(0.2, 1e-10)
  end

  it "accelerates bodies towards each other" do
    bodies = [
      Gravitas::Body.new(-1.0, 0.0, 0.0, 0.0, 1.0),
      Gravitas::Body.new(1.0, 0.0, 0.0, 0.0, 1.0),
    ]

    simulation = Gravitas::Simulation.new(bodies)
    simulation.step

    simulation.bodies[0].vx.should be > 0.0
    simulation.bodies[1].vx.should be < 0.0

    simulation.bodies[0].x.should be > -1.0
    simulation.bodies[1].x.should be < 1.0
  end

  it "conserves total momentum" do
    bodies = [
      Gravitas::Body.new(-1.0, 0.0, 0.0, 0.0, 2.0),
      Gravitas::Body.new(1.0, 0.0, 0.0, 0.0, 3.0),
    ]

    simulation = Gravitas::Simulation.new(bodies)

    100.times { simulation.step }

    momentum = simulation.bodies.sum do |body|
      body.mass * body.vx
    end

    momentum.should be_close(0.0, 1e-10)
  end

  it "tracks simulation steps" do
    simulation = Gravitas::Simulation.new([
      Gravitas::Body.new(0.0, 0.0, 0.0, 0.0, 1.0),
    ])

    10.times { simulation.step }

    simulation.steps.should eq(10)
  end
end
