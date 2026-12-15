class_name Layers
extends RefCounted
## Physics layer bits (Project Settings > Layer Names shows the same names).
## Keeping runners, obstacles and triggers on separate layers lets Jolt skip pairs
## that can never interact (e.g. triggers vs. world), which is the cheapest optimisation.

const WORLD := 1        ## static level geometry, moving platforms
const RUNNER := 2       ## player + AI
const OBSTACLE := 4     ## dynamic obstacles (spinners, hammers, barricades, crates)
const TRIGGER := 8      ## areas: checkpoints, finish line, boost pads

const RUNNER_MASK := WORLD | RUNNER | OBSTACLE
const OBSTACLE_MASK := WORLD | RUNNER | OBSTACLE
