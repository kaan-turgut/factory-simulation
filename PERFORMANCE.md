# Chicoletti Van Miller scalability profile

**CPU-side 3D rendering was the first limit.** The 64-machine test held 30 FPS. The 128-machine stress test dropped to 15.7 FPS, with a median 50.3 ms spent in the CPU renderer against a 33.3 ms frame budget.

## Controlled runs

Godot 4.7.2 Compatibility on a Mac with an Apple M4 Pro and macOS 26.6.2. Render runs used the existing 30 FPS cap, 1280 × 800, 2× MSAA, one shared light, and one dashboard with its warehouse inspector open. After 45 warm-up frames, each run measured 150 frames with identical simulated input at 20×. The camera fit all copies in view. Each copy used the existing production line, six workers, eight carts, and one forklift. The copies shared a rendered world and ran independent jobs and inventories.

Headless timings cover 7,200 aggregate ticks per size across three runs. Each tick advanced every copy by 0.25 simulated seconds. The measured windows included production, transport, and periodic dispatch. The default-sized crew and cart pool also measured 0.010 / 0.016 ms per tick at p50 / p95.

| Lines | Machines / workers / forklifts | Simulation step p50 / p95, ms | CPU rendering p50 / p95, ms | Median visible-pass draws | Rendered FPS |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 4 / 6 / 1 | 0.011 / 0.016 | 5.26 / 9.06 | 998 | 30.0 |
| 4 | 16 / 24 / 4 | 0.046 / 0.067 | 8.32 / 8.80 | 2,189 | 30.0 |
| 8 | 32 / 48 / 8 | 0.094 / 0.133 | 13.73 / 14.76 | 4,377 | 30.0 |
| 16 | 64 / 96 / 16 | 0.188 / 0.263 | 24.42 / 25.95 | 8,753 | 30.0 |
| 32 | 128 / 192 / 32 | 0.393 / 0.557 | 50.26 / 59.04 | 17,505 | 15.7 |

## What accounts for the time

- **Rendering and GPU.** At 32 lines, disabling 3D drawing restored 30.0 FPS with simulation, world updates, physics, and HUD still running. Rendering at 960 × 600 reached 16.5 FPS. Metal traces measured **1.21, 3.79, and 6.01 ms** of GPU execution per rendered frame at 1, 16, and 32 lines. These are means from the union of Godot's active GPU intervals in separate traced runs. In the 74-frame stress trace window, Godot was GPU-active for 8.6% of elapsed time. The CPU rendering path was the limit at the tested resolution. Godot's Compatibility GPU timer returned zero, so the GPU figures use the independent trace. [Apple Metal System Trace](https://developer.apple.com/metal/tools/)
- **Simulation and navigation.** At 32 lines, simulation took a median 1.06 ms per rendered frame. Advancing 128 walkers along existing waypoints took 0.024 / 0.032 ms per tick at p50 / p95. In one line, increasing the floor crew from 4 to 64 raised the median tick from 0.011 to 0.030 ms. The instrumented floor-worker update averaged 7.0 and 25.6 µs per tick respectively, including about two job-list builds per tick in both cases. The nearest-idle-worker scan can get more expensive when many jobs become eligible together.
- **Physics.** Median values of the engine's published one-second physics maxima ranged from 0.03 to 0.18 ms across the visible runs. At 896 colliders, a separate warm picking test measured 0.95 µs per ray at the median. The current workload uses static picking bodies and timed waypoints. A shared fleet with collision avoidance needs a separate benchmark. [Godot 4.7.2 monitor implementation](https://github.com/godotengine/godot/blob/4.7.2-stable/main/main.cpp#L5029-L5051)
- **Inventory, animation, and UI.** At 32 lines, the median world refresh, animation, and HUD update took 3.01, 1.60, and 0.04 ms respectively. At eight lines, hiding only rendered stock reduced median draw calls from 4,377 to 2,913 and median CPU render time from 13.73 to 10.18 ms. The refresh path still scans pallet slots and rewrites status values each tick-driven frame. Logistics views scan the worker and cart arrays for each matching view. The HUD formats text and reapplies control state each refresh.
- **Grid and placement.** The floor and deck lines share one mesh surface. Building the overlay took a median 0.45 ms with 33 labels at 64 × 26 and 1.21 ms with 305 labels at 512 × 256. At eight lines, toggling the repeated overlays off cut median draws from 4,377 to 3,840. Cursor projection still runs each frame even when the view and pointer are still. Full placement validation is a separate cost. For the same valid move in a 128 × 64 hall, p95 rose from **3.25 ms** to **12.26 ms** with 60 extra off-route obstacles and **21.55 ms** with 120.

## Priorities for expansion

1. **Batch repeated visible stock.** Instance cartons, wafers, and repeated cart parts by mesh and material. Use zone-level batches so areas outside the camera can be culled. Retest the 16- and 32-line cases at the same cap and resolution.
2. **Update views when state changes.** Index actors by ID. Refresh inventory slots, labels, and HUD fields when their values change, and skip idle transforms and unchanged cursor projections. Prioritize the world refresh over the single-dashboard HUD.
3. **Keep planning and live navigation separate.** Use a spatial index to filter obstacle checks as placement grows. The current waypoint mover has room to scale. Benchmark task assignment and aisle contention when adding shared traffic, since today's single-line reservations were exercised independently in each copy.

## Phase 3 regression

The legacy workload was rerun on the same Apple M4 Pro and Godot 4.7.2 Compatibility setup, at 1280 × 800 and the original 30 FPS cap. This isolates regressions in the earlier line and world workload. The separate ERP test below uses the actual Phase 3 scene.

| Lines | Legacy step p95, baseline → Phase 3 (ms) | Legacy CPU rendering p50, baseline → Phase 3 (ms) | Phase 3 FPS |
| ---: | ---: | ---: | ---: |
| 1 | 0.016 → 0.016 | 5.26 → 5.63 | 30.0 |
| 4 | 0.067 → 0.064 | 8.32 → 8.52 | 30.0 |
| 8 | 0.133 → 0.128 | 13.73 → 13.73 | 30.0 |
| 16 | 0.263 → 0.258 | 24.42 → 24.33 | 30.0 |
| 32 | 0.557 → 0.510 | 50.26 → 47.81 | 17.1 |

At 32 lines, median CPU rendering still exceeded the 33.3 ms frame budget and median simulation work was 1.05 ms per rendered frame. The GPU was not independently traced again in this run. The legacy comparison exercises independent lines. The current ERP manages one shared production line.

The active ERP benchmark ran the same released 100-box milk order at 20× in three separate runs, each with 45 warm-up and 150 measured frames. Each ended at 45 cartons packed and four stored pallets, with 1,946 scene nodes. Memory is the median reported by Godot's static-memory monitor.

| Terminal state | FPS | CPU rendering p50 (ms) | Simulation per frame p50 (ms) | Engine-tracked memory p50 (MiB) |
| --- | ---: | ---: | ---: | ---: |
| Closed | 30.0 | 5.17 | 0.282 | 61.83 |
| Dashboard open | 30.0 | 5.41 | 0.262 | 62.42 |
| Closed after eight open/close cycles | 30.0 | 4.95 | 0.266 | 62.43 |

The first open added about 0.59 MiB of engine-tracked memory. After eight cycles the footprint stayed near that level, and the terminal refresh timer was stopped. The dashboard test covers a short interactive session. Large planning datasets, multi-line ERP scheduling, and long-session memory retention need separate benchmarks.

## Phase 4 regression

Godot 4.7.2 Compatibility on the same M4 Pro, at 1280 × 800 and the 30 FPS cap. Each run used 45 warm-up frames and 150 measured frames at 20×. The single-order runs used the Phase 3 100-box milk workload. Each packed 45 boxes and stored four pallets by the end of the sample.

| Phase 4 workload | FPS | CPU rendering p50 (ms) | Simulation per frame p50 (ms) | Engine-tracked memory p50 (MiB) |
| --- | ---: | ---: | ---: | ---: |
| One order, terminal closed | 30.0 | 5.27 | 0.427 | 63.65 |
| One order, dashboard open | 30.0 | 5.67 | 0.412 | 64.25 |
| Two active routes, terminal closed | 30.0 | 6.45 | 0.481 | 63.92 |

Against the Phase 3 closed-terminal run, the matched single-order median increased by 0.10 ms in CPU rendering, 0.145 ms in simulation work per frame, and 1.82 MiB of engine-tracked memory. The parallel run used a later window with two committed routes and ended with 88 cartons packed and eight pallets stored. It exercises contention but uses a different production state from the matched comparison. GPU execution was not traced in these samples.

The headless legacy workload’s p95 tick times at 1, 4, 8, 16, and 32 lines were 0.018, 0.070, 0.144, 0.272, and 0.561 ms. The matching Phase 3 figures were 0.016, 0.064, 0.128, 0.258, and 0.510 ms. The legacy harness uses independent lines and excludes ERP and shared resource scheduling.

## Build Mode

Native Godot 4.7.2 Compatibility on the same M4 Pro at 1280 × 800 and the 30 FPS cap. The factory was paused. Each case sampled 150 frames after 45 warm-up frames. The drag case submitted a distinct snapped Oven 02 position per measured frame. Of those, 43 passed placement validation.

| Mode | Rendered FPS | Factory update p50 / p95 (µs) | Preview p50 / p95 (ms per new cell) |
| --- | ---: | ---: | ---: |
| Pre-editor checkpoint | 30.0 | 69 / 133 | — |
| Editor closed | 30.0 | 63 / 127 | — |
| Build Mode idle after camera settled | No redraws in sample | 46 / 75 | — |
| Placement preview | 30.0 | 6 / 31 | 0.89 / 6.00 |

The factory-update column excludes the separately timed preview. Preview validation runs when the snapped cell or orientation changes and reuses cached results on revisits. A confirmed edit rebuilds the view and collision geometry. This short run measures the existing hall and waypoint routes.

## Phase 5 scheduling

Godot 4.7.2 Compatibility, Apple M4 Pro, 1280 × 800, 30 FPS cap, and 20× simulated time. Native runs used 45 warm-up frames and 150 measured frames. The explicit-stage runs prepared coated stock by executing the upstream orders, then sampled an active 100-box packaging order with 1,000 future baking operations in the schedule. The open board was scrolled to a range with scheduled bars. Each run below packed 14 cartons and stored one pallet by the end of the sample.

| Workload | FPS | CPU rendering p50 / p95, ms | Simulation per frame p50 / p95, ms | Engine-tracked memory p50, MiB |
| --- | ---: | ---: | ---: | ---: |
| Checkpoint, combined route, ERP closed | 30.0 | 5.13 / 8.77 | 0.51 / 0.91 | 66.37 |
| Phase 5, same combined route, ERP closed | 30.0 | 5.09 / 8.21 | 0.56 / 0.94 | 68.44 |
| Phase 5, explicit stages, board closed | 30.0 | 4.92 / 8.47 | 0.39 / 0.74 | 79.40 |
| Phase 5, explicit stages, board open | 30.0 | 5.53 / 7.72 | 0.34 / 0.62 | 80.27 |

In the matched explicit-stage runs, the open board added 0.87 MiB of tracked memory and 0.61 ms of median CPU render time. The simulation measurements vary across runs. Both workloads stayed below the frame budget. The combined-route checkpoint comparison isolates the added scene and application overhead from the different production model and the 1,000-order dataset. GPU execution was unmeasured in Phase 5.

The existing headless regression measured legacy p95 tick times of 0.018, 0.072, 0.142, 0.285, and 0.571 ms at 1, 4, 8, 16, and 32 independent lines respectively, with zero reported mass error. The corresponding Phase 4 results were 0.018, 0.070, 0.144, 0.272, and 0.561 ms.

Live dispatch reads a queue of released stage orders. The Gantt caches scheduled rows by schedule revision and paints the visible resource and time ranges. Finite-slot edits still scan the relevant bookings, and MRP sorts dated requirements and receipts when run. Benchmark those editing operations separately before scaling to substantially larger scheduling horizons.

## Product standards and filled-wafer expansion

The Godot 4.7.2 runs below use the same Apple M4 Pro and 30 FPS cap. The headless script samples aggregate CPU time for quarter-second ticks with at least one active commitment. The classic case uses eight cartons of FG-1001 on the checkpoint and the expanded factory. The expanded classic route adds a cooling order and uses the new rates, so the timing windows cover different amounts of production and transport. Both finish with 40 kg.

| Independent halls | Checkpoint classic p50 / p95, µs | Expanded classic p50 / p95, µs | Concurrent filled orders p50 / p95, µs |
| ---: | ---: | ---: | ---: |
| 1 | 25 / 44 | 29 / 50 | 33 / 61 |
| 4 | 97 / 175 | 116 / 198 | 132 / 242 |
| 8 | 194 / 343 | 230 / 391 | 265 / 484 |

The classic run used 2,029 active ticks at the checkpoint and 6,033 in the expanded hall. Per hall, worker cart pushing rose from 350.75 to 539.25 simulated seconds. The filled workload scheduled 40 milk-vanilla cartons and 24 mini hazelnut cartons, finished with 248 kg, and peaked at three committed operations and two busy floor workers per hall. It measured 50,550 active ticks and 5,627 simulated worker pushing seconds. The higher worker time reflects two longer routes and shared-cart traffic.

An initial expanded classic run measured 55 µs p95 at one hall. Reusing the floor job list until a worker claims a task removed one job-list rebuild from most ticks. The final classic run measured 50 µs p95, compared with 44 µs on the checkpoint.

Native background windows used 1280 × 800, the Compatibility renderer, 45 warm-up frames and 150 measured frames at 20×. Classic samples started at active packaging. The concurrent sample began once two orders were committed and both floor workers had jobs.

| Native workload | FPS | CPU rendering p50 / p95, ms | Engine memory, MiB | Nodes |
| --- | ---: | ---: | ---: | ---: |
| Checkpoint classic | 30.0 | 9.58 / 10.90 | 68.47 | 2,404 |
| Expanded classic | 30.0 | 8.86 / 9.99 | 72.88 | 2,682 |
| Concurrent filled orders | 30.0 | 8.66 / 9.50 | 73.02 | 2,682 |

The expanded hall adds 278 scene nodes and about 4.4 MiB to the matched classic rendering run. The native samples held the frame cap. The wider hall changes camera framing, so the lower CPU render timings apply to these views. GPU execution was unmeasured. These runs are separate from the earlier Phase 5 scheduling-board workload.

To reproduce the headless workloads from the project directory, run:

```sh
godot --headless --path . --max-fps 30 --script res://tests/benchmarks/product_expansion_benchmark.gd
godot --headless --path . --max-fps 30 --script res://tests/benchmarks/product_expansion_benchmark.gd -- filled
```

## Detailed equipment and crew (Nov 2026)

Godot 4.7.2 Compatibility, M4 Pro, 1280 × 800, 30 FPS cap, default ERP scene with a new simulation instance, 60 warm-up and 150 measured frames. Both builds ran from clean copies of the same commit; the second adds only the new `world/` visuals. Render CPU is the viewport's measured render time plus frame setup.

| View | Build | Draw calls p50 | Primitives p50 | Render CPU p50 / p95 (ms) | FPS |
| --- | --- | ---: | ---: | ---: | ---: |
| Home overview | Before | 816 | 137,336 | 5.75–6.14 / 6.24–6.72 | 30.0 |
| Home overview | After | 976 | 205,260 | 6.30–6.40 / 6.99–7.02 | 30.0 |
| Close-up (spreader) | Before | 652 | 109,022 | 3.21–4.51 / 3.62–6.04 | 30.0 |
| Close-up (spreader) | After | 810 | 180,374 | 4.27–4.53 / 6.04–6.12 | 30.0 |

Ranges are two runs each. The new models add about 0.3 ms of render CPU per frame. GPU time was not measured (the Compatibility GPU timer reports zero).

## Chewing gum hall (Nov 2026)

The same setup as above: the default new simulation instance and the home overview, which shows the whole hall, measured over two runs each. The comparison base is the previous commit, without the gum hall.

| Build | Draw calls p50 | Primitives p50 | Render CPU p50 (ms) | FPS |
| --- | ---: | ---: | ---: | ---: |
| Before gum hall | 888 | 205,844 | 6.30–6.36 | 30.0 |
| With gum hall (9 machines) | 1,097 | 253,664 | 7.03–7.06 | 30.0 |

## Zoned layout and site details (Nov 2026)

The setup matches the gum hall run above, with the new standard layout and the site details (walkways, safety zones, offices, canteen, workshop, pallet store, kitting, marshalling). Results are from two runs.

| Build | Draw calls p50 | Primitives p50 | Render CPU p50 (ms) | FPS |
| --- | ---: | ---: | ---: | ---: |
| Gum hall, previous layout | 1,097 | 253,664 | 7.03–7.06 | 30.0 |
| Zoned layout with site details | 1,172 | 320,068 | 7.13–7.21 | 30.0 |
| With wall pipes and cartons; dock squares and aisle paint removed (one run) | 1,229 | 363,590 | 5.99 | 30.0 |

## Day-night cycle (Nov 2026)

Godot 4.7.2 Compatibility, M4 Pro, 1280 × 800, **uncapped** (max FPS 0, vsync off), default ERP scene with a new simulation instance, home overview, playing at 1×, 60 warm-up and 300 measured frames. The time of day was set with `daylight.apply(hour)`.

| Build / time of day | Draw calls p50 | Primitives p50 | Render CPU p50 (ms) | Uncapped FPS |
| --- | ---: | ---: | ---: | ---: |
| Before (fixed daylight) | 2,018–2,048 | 0.91–1.07 M | 5.16–5.83 | 137–143 |
| Noon (12:30) | 2,018 | 1.07 M | 4.5–5.5 | 119–145 |
| 06:00 start (low sun, long shadows) | 2,131 | 1.23 M | 4.9–5.6 | 114–143 |
| Midnight (no sun shadows) | 1,294 | 0.58 M | 3.6 | 143–145 |

Uncapped FPS varied by about 25 FPS between back-to-back runs of the same hour, so it does not separate the hours. Draw calls and primitives do: noon matches the old fixed sun exactly, a low sun adds about 15 % primitives to the shadow pass, and night skips the shadow pass. The cycle itself retunes at most once per simulated minute.

## Panned-nut line (Nov 2026)

Same M4 Pro, Godot 4.7.2 Compatibility, 1280 × 800, uncapped and without vsync, home view of a new instance, median of 300 frames after 120 warm-up frames. Before the nut line: 6.90 ms (145 FPS), about 1.23 M triangles and 2,131 draws per frame (shadow passes included). With the roaster, pouch packer, their staged supplies and department signs: 6.89 ms (145 FPS), about 1.29 M triangles and 2,311 draws. The Blender models merge per material (about 12.4 k and 9.8 k triangles). Panned pieces are multimeshes of 100-triangle pieces (150 per pan, 180 on the roaster's cooling sieve) drawn only within 50 m and only while a batch runs or cools.

## Zoned floor plan (Dec 2026)

Godot 4.7.2 Compatibility, Apple M4 Pro, 1280 × 800, uncapped with vsync off, default ERP scene with a new simulation instance at the home view, 60 warm-up and 150 measured frames (`tools/dev/fps.gd`). Both builds measured the same way.

| Plan | Frame p50 / p95, ms | FPS | Draw calls p50 | Primitives p50 | Nodes |
|---|---|---|---|---|---|
| Aisle plan, 120 × 75 m (previous commit) | 6.90 / 6.95 | 145 | 2,311 | 1,288,432 | 5,000 |
| Zoned plan, 192 × 72 m | 6.90 / 7.00 | 145 | 1,410 | 1,028,969 | 5,305 |

The larger building is framed from further away, so fewer detail meshes are inside their visibility ranges. The room walls add about 300 nodes and are merged per wall run. Walls between the camera and its focus switch to a low stub instead of fading, so the cutaway adds no transparency.

## Rebuilt wafer process (Dec 2026)

Same setup as the zoned-plan entry above (`tools/dev/fps.gd`, two runs, identical results). The old extruder, mezzanine, ovens, coaters, spreader, cutter and tunnel were replaced by the batter mixer, two baking lines, the filling line, the coating kitchen and two coating lines.

| Build | Frame p50 / p95, ms | FPS | Draw calls p50 | Primitives p50 | Nodes |
|---|---|---|---|---|---|
| Old wafer machines (previous commit) | 6.90 / 7.00 | 145 | 1,410 | 1,028,969 | 5,305 |
| New wafer lines | 6.89 / 8.2 | 145 | 1,385 | 1,063,709 | 5,013 |

The Blender models merge per material like the nut line. Wafer sheets on the baking lines are triplanar-textured boxes, not instanced meshes. The p95 is about 1 ms higher than before; p50 is unchanged.
