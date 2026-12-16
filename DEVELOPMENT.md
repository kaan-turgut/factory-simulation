# Production planning and execution

`erp/scheduling.gd` resolves the stage and its eligible work centers from `master_data/scheduling.json`, then calculates a finite planned interval. `erp/operations.gd` owns order state, immediate-component availability, reservations, and the stock ledger. `erp/stage_mrp.gd` explodes requirements by BOM level and dates, nets scheduled supply and firmed planned orders, sizes lots, raises exception messages, and converts planned orders. `ui/scheduling_board.gd` draws the visible time and resource ranges and delegates changes to the scheduling model.

Release freezes a one-operation routing and immediate BOM. The fixed-step line locks the work center once the planned start has arrived and records actual start when processing first takes place. Every stage runs in a production cell (`simulation/production_cell.gd`); the Packer 01 path through Packaging WIP is the only machine-specific execution left in `production_line.gd`. Quantities stay with the producing order through carts, tanks and cell WIP. The SFG dock posts receipts before that material becomes available to another order. The same dock issues reserved stock to a downstream order's cart. Packing finishes when its final pallet reaches a warehouse slot.

## Dates and limits

- Dates and calendar intervals use simulated seconds. Each configured daily interval is available for new starts and finite planned slots. An already committed operation can overrun an interval and records the delay. The example calendars are 24/7.
- Batch estimates count all batches, including the last partial batch. Handling and setup allowances reserve time conservatively. Shared workers, aisle use, stock dock time, and warehouse space can delay actual execution.
- Pegging connects immediate component supply to downstream requirements. Material at a common location is fungible by material code after receipt. Pegging does not grant exclusive access to stock. A release reserves available physical stock.
- One line shares a timed shuttle, the cart aisle and the stock dock. The scheduler reserves machine time. Actual worker, cart, forklift and warehouse availability is resolved by the simulation. Production standard yield can post scrap. The demo recipes use full yield.
- Finished quantities are entered in boxes. Storage and inventory movements use base units, including kilograms for all food materials. The order also reports released quantity, produced and received mass, and unproduced mass.

## MRP planning objects

Planned orders are documents in the ERP book, separate from executable orders. MRP regenerates unfirmed planned orders on every run (regenerative planning) and reuses a number while the same planning key still needs supply. The key is the type, the requirement document and the material. A firmed planned order is never changed by MRP. Its output counts as unpegged supply and its components are exploded as dependent requirements. Changing a planned order's quantity or date firms it.

Lot sizing runs while a material is netted. A period lot (`PB`) stays open for its period and grows when later requirements in that window are short. Fixed lots (`FX`) create as many fixed-size lots as needed. Minimum, rounding and maximum apply to the other procedures. Make lots are scheduled backward from their availability date once the material is fully netted, so a combined lot explodes its components once. Safety time moves that date earlier. Finished goods stay lot-for-lot because demand coverage counts each linked order against a single demand.

Exceptions are computed during netting. Movable receipts are created orders, released orders, open POs and firmed planned orders. Each receipt records its earliest on-time use for the postpone message (30-minute tolerance). Unused or partly used receipts get cancel or excess messages. Released and created orders with pegs are checked against their parent's planned start.

MRP still assumes unlimited capacity. Conversion schedules each order in the first free finite slot, which can be later than the backward-scheduled date. The resulting gaps show as exceptions on the next run.

## Raw-material warehouse capacity

RM-WH capacity is counted in pallet positions (`storage_capacity.json`, 90 by default). `catalog.positions(code, qty)` rounds each racked material up to whole pallets using its `pallet_qty`; tank, pallet-store and shelf materials need none. `operations.raw_room(code)` is the quantity that still fits, counting the material's own part-full pallet. Only PO receipts and returns from station staging are limited. Stock adjustments record what is physically there and may exceed capacity.

A due PO puts away what fits once per simulated second. The remainder stays on the PO as `at_dock`, `dock_seconds` counts the wait, and the PO stays `Partial` until the rest fits. MRP walks the dated rows of racked materials from current RM-WH stock, minus reservations not yet covered by staged stock, and raises `storage_full` on the first receipt that would exceed capacity. It also raises `at_dock` for waiting deliveries.

The capacity comes from a full-rate day. Equal boxes per SKU within each family run at the family's pooled bottleneck: the cooling tunnel for wafers (old process), about 2,670 boxes a day, and gum conditioning, about 4,040 boxes a day. Exploded to purchased materials and rounded to whole pallets per material, that needs about 82 positions. The panned-nut family, at the pouch packer's 2,160 boxes a day, adds about 20 positions (kernels, glaze, film, cartons and more coating and syrup), so all three families at full rate need about 100; the 90 positions are deliberately kept, making the racks a planning constraint when nuts run alongside the other lines. Opening stock uses 84 since the batter recipe gained lecithin, soda and salt. The 82-position day was measured on the old wafer process and has not been re-derived for the new lines.

## Stage overlap

Planned durations come from `Scheduling.duration`: stage handling, setup, and the rate standard's machine time multiplied by `Scheduling.process_factor` (1 + `process_time_buffer`). The buffer only affects planning; execution follows the equipment.

`scheduling.json` carries `overlap` (`enabled`, `first_lot_kg`) and a `start_kg` on each stage that can start on part of a manufactured input. `Scheduling.overlaps(catalog, stage, input)` is true when overlap is on, the stage has a start quantity and the input is made in house. Purchased inputs keep the full-availability rule.

`ERP.shortages(order)` is the release rule. An overlapping input needs `start_quantity` in stock (`component_available`) and an outlook of at least the full need, where `outlook = accessible stock - all reservations + pending_output`, and `pending_output` is the unreceived target of released and running orders of that material. Release then reserves the full quantity, so reservations may exceed stock until the upstream stage delivers, and records `order.incoming`. Stage execution already read live stock, so a released stage simply waits for input carts. `transition` refuses to cancel a released upstream order while reservations exceed stock plus other pending output.

Planning mirrors it. A lot that feeds an overlapping consumer starts at `min(due - first_output, consumer finish - duration)`, where `first_output` is the duration of the consumer's start quantity. MRP netting lets a scheduled receipt serve such a need if its first lot is there in time and its last lot is done by the consumer's finish. Output that released orders have already claimed is not offered to other requirements. `Scheduling.supply_late` is the shared check for the MRP exception and the order detail warning.

Saves keep their catalog, so a save without `overlap` keeps the old rule.

## Floor plan and lanes

A layout file defines `size`, `plan` (the plan family), `lanes` and `objects`. The five routing lanes are grid Z values: `cart` and `walk` for the floor crew, `supply` for the material handler, `lift` for the forklift and `rear` for the legacy rear approach. Optional `aisle_end`, `lift_home_x`, `crew_home_x` and `reserved` rectangles place the forklift home, crew home and the cells the editor keeps clear. The Layout class exposes them as `cart_lane`, `walk_lane`, `supply_lane`, `lift_lane` and `rear_lane`. The old constants remain only as defaults for the original plan.

The zoned plan (`zones-v1`, the default) adds `lanes.hall`, the grid Z span of the main transfer hall, and `rooms`. Each room has an `id`, `name`, `rect`, an `aisle` (the room's own cart lane), `doors` as `[centre x, width]` on its hall-side wall, and `walls` (`door`, `west`, `east`; the outer hall walls and the warehouses' own walls close the rest). A `staff` room has no aisle and only reserves space. `Layout` turns the walls into routing obstacles (`_walls`) and wall runs for the 3D view (`wall_runs`), and refuses footprints that cross a wall. All hall lanes run in the hall. A stop inside a room reaches a hall lane straight through a door when one lines up, else along the room's own lane (`_room_lane`: the room aisle plus the hall lanes' small offsets) to a door and out (`_aisle_approach`). Doors are ranked by the whole trip (`toward_x`), so `_cached_approach` keys room stops by destination too. Trips within one room stay on its aisle (`_floor_route`). The forklift uses doors at least `LIFT_DOOR` (4 m) wide (`_lift_route`, `_lift_leg`), and the FG store's door opens straight onto the hall (`warehouse_entry_path`). `cart_heading` reads a room's aisle for stops inside it.

The wafer room holds two rows facing its aisle: at the rear the batter mixer, Baking Line 01 and 02, the coating kitchen and the cream mixer (turn 0), at the front the 29 m filling line and Coating Line 01 and 02 (turn 2). Its three doors (x 42, 77 and 101) line up with the gaps between the front-row lines. The cream mixer moved to the rear row's east bay in Dec 2026 to make room for the filling line's packing belt. The three cart parking bays stand on the front edge of the hall beside the SFG store's door. Every cart hand-off runs parking → SFG store → machine → parking.

Measured on the old wafer process, the zoned plan cost some throughput against the aisle plan (SFG hand-offs are 30–50 m instead of 7–35 m); the figures have not been re-measured for the new lines.

`Layout.plan_file(plan)` maps a plan id to its defaults file (`factory_layout_aisle.json` for `aisle-*`), and `layout.defaults()` builds a plan's defaults for the Default button and save refits. Tests written for the aisle plan's geometry build it with `Layout.new(Vector2i.ZERO, "", {}, false, "aisle-v1")`.

The aisle plan is double-loaded: machines on both sides of one six-metre aisle, north-row machines facing south and south-row machines turned 180° with their input and output docks swapped, so material still flows west to east. Docks and supply stops sit inside the aisle. Each lane runs in the clear strip between the two rows' cart bodies, so cart and walk lanes are one to two metres wide and the supply and forklift lanes use the full aisle. The forklift drives the aisle to the east side, north along the east wall and into the shipping door. The packing block keeps its belt geometry: the palletizer's front edge lines up with the row, with the packer set back four metres. `Platform` carries a `stage` dock for the ingredient stop, where the original plan used a fixed point.

Layouts record their plan, and zoned layouts also their rooms. `Layout.new` still builds the original plan (`legacy`, `factory_layout_legacy.json`) and the aisle plan (`aisle-v1`) for the geometry tests, but both were drawn around the old wafer machines and no loadable save uses them. Layout files made in Build Mode carry a `plan` and only apply to the same plan.

## Persistence

Save version 11 (`erp/save_game.gd`) stores the planning catalog, planned orders and their numbering, schedule, BOM and routing snapshots, open reservations, movement IDs, pegging, progress, standards, cleaning rules, operating factors, in-flight cell state (`_execution`), carts, jobs, the forklift, the shuttle and the packing path. Loading restores them without replaying events. Any other version is refused with `Save.OUTDATED`; there is no migration from the old wafer process.

## Wafer process

Seven stages: `batter` → `bake` → `fill` (with `cream`) → `coat` (with `temper`) → `pack`. Each routing has exactly one operation (catalog validation).

- **Pipe tanks.** `Catalog.PIPE_LOCATIONS` (`BATTER-TANK`, `COAT-TANK`) hold materials that never travel by cart. A cell whose output material lives in a tank has an empty `output_port`; it pumps its output in with `erp.receive_stage`, limited by `erp.tank_room(location)` (capacity in `storage_capacity.json`), and shows "Waiting for tank space" when full. A cell whose input lives in a tank pumps it with `erp._consume` (`ProductionCell.piped`) instead of queueing a cart job. Validation checks that pipe materials have no output dock and that every input is reachable from SFG-WH or a tank.
- **Line model.** `production_standards` model `line`: a feed `rate`, a hold-up `internal_kg` and `residence_seconds`. Feed enters as dated cohorts; the yield is applied on entry, so WIP produced and scrap are posted when material goes in and the output appears one residence time later. Planning uses quantity / rate plus one residence. Baking (yield 0.5, water) and filling (0.94, trim) post their loss as scrap; there is no rework.
- **Composite lines.** The filling line is one work center for spreader, book cooler, cutter and a hand-packing belt; the coating line one for enrober, cooling tunnel and a hand-packing belt.
- **Hand-packed outfeed (filling and coating lines).** Work-center technical data `crate_kg` (7.5, a sixth of a 45 kg cart), `packers` (4, two a side) and `collect_at` (0.8) turn on crate packing in `production_cell`: product leaving the line goes into the packers' open crates (`packing`, at most one crate each), every full crate onto the filled-crate stacks (the output buffer, `output_kg` 180 = 24 crates), the last crate of an order part-filled. With the stacks full the packers fill their own crates and then the whole line stops (`blocked()`: nothing enters or leaves; state "Stopped: crate stacks full", machine BLOCKED). A cart is called once the stacks reach 80 % (20 crates) or the order is done, and takes whole crates (six per cart). `Scheduling.first_output` plans the first lot of such a center at the trigger level, because nothing reaches stock before the first cart. The coating lines (WC-COL-01/02) pack the same way with `container` "pan": four packers, 7.5 kg pans, two rack trolleys of eight (`output_kg` 120), cart called at 13 pans; the stopped state reads "Stopped: pan trolleys full". `container` ("crate" or "pan") only changes wording. The 3D views (`world/wafer_models.gd`) are built from segments but share one beacon and state.
- **Removed.** DOUGH-01, RAW-01, BLOCK-*, COOLED-*, the WAFER-01…04 combined routes, `route_for`/`estimate`, `explicit_planning`, the sandbox mode, the mezzanine crew, raw carts, SFG-DECK, RM-STAGE and COAT-IN. The old machine models stay in `world/industrial_models.gd` and `world/processing_models.gd` for reuse; layouts without `Platform` skip the mezzanine code paths.

## Validation

Use `tests/detailed_scheduling_test.gd` for the milk-wafer demand through shipment scenario, concurrent work centers, finite windows, in-flight save/load, MRP conversion, and Gantt input. The commands in README run the existing routing, transaction, layout and physical simulation regressions. See PERFORMANCE.md for measurements.

## Chewing gum family

The gum stages are `gum_mix`, `gum_form`, `gum_condition` and `gum_coat`. They run in the same stock-to-stock production cells as the filled-wafer stages. Any work center with an input dock runs as a cell, and `Catalog.PREPARATION_STAGES` and `SINGLE_INPUT_STAGES` hold the recipe rules. A batch cell whose recipe has a semi-finished input (a coating pan) charges itself once its input stock and the staged supplies cover a batch. Cream-style batches still load purchased ingredients by cart.

Supply locations can be shared. `Layout.SHARED_SUPPLY` lets the three pans draw from **GUM-PAN-IN** and both gum packers from **GUM-PACK-IN**. The shuttle delivers to the station named in `SUPPLY_STATIONS`.

Equipment behind other rows reaches the cart aisle through `Layout._grid_approach`, an axis-aligned grid search. It runs only when the direct and single-detour approaches fail, so existing routes stay as they were.

Saves made before a family existed gain its master data on load (`_add_new_master_data`): new rows are added, and capability lists only gain entries. Its new equipment is placed at its default cells, or `Layout.fit_appended` moves the whole new group to the nearest place where the plan validates.

## Panned nuts and dragées

Three stages: `nut_roast` → `gum_coat` → `pack`. `nut_roast` is a preparation stage (`Catalog.PREPARATION_STAGES`): the roaster is a batch cell that loads purchased kernels by cart from **NUT-IN**, like the gum mixer. Pan coating reuses the gum stage id `gum_coat` on purpose: the pans are one work center type with one operation, and the routing's operation type must equal the work center's. The pans gained the `Panned nuts` category and the four panned materials; their stage BOMs follow the pan rule (one semi-finished centre plus kilogram coating supplies). The Pouch Packer is a packaging cell with its own supply location, **NUT-PACK-IN**.

Every nut material is in cleaning group `nuts`. `NUT-ALLERGEN` (from `nuts` to anything else, 1,200 s, any operation) makes nut-to-gum on a pan expensive while gum-to-nut stays a shell change, which gives the pan schedule a direction to prefer.

`Layout.fit_appended` now moves appended equipment in clusters. A save made before the family gets both new machines; they sit far apart, so when the owner's floor occupies one default spot only that machine moves to the nearest place where the plan validates. The whole-group move is still tried first, so families that were added together (the gum hall) keep their arrangement.

The roaster's docks are data offsets (`[-1.7, 0, -5.6]` and `[-0.3, 0, -5.6]`), set when it stood between Coater 02 and the cooling tunnel on the aisle plan.

## Product standards

The scheduler resolves a dated standard using material, operation, resource, and optional routing or production-version scope. A more specific scope takes precedence. Standard values and cleaning rules freeze on release. A work center's maximum limits its effective runtime flow.

The production cell reuses the floor worker queue for its cart inputs and outputs. Two-input lines (filling, coating) have separate buffers per input. Batch cells load from shuttle-delivered station stock. Line and residence cells track dated lots in a bounded internal buffer and release material after its residence. Packaging Line 02 carts whole cartons to the shared palletizing dock. Worker claims carry material identity through pickup, unloading, and save/load.

The planner calculates continuous and packaging duration from the native standard, batch duration from batch count and handling times, and line and tunnel duration from throughput plus residence. It adds transfer allowance and planned setup. Actual congestion, travel, and operating factors affect completion.

- [x] Inspect existing architecture and create checkpoint 8d02e9b.
- [x] Record baseline tests and headless performance.
- [x] Validate external standards, capabilities, and cleaning rules.
- [x] Use standards in scheduling, release snapshots, operating factors, and ERP.
- [x] Add cream, sandwiching, cutting, cooling, second packer, and the new product family.
- [x] Integrate worker carts, raw supply, pallet logistics, and editable placements.
- [x] Validate multilevel MRP, concurrent execution, residence time, and persistence.
- [x] Run all nine regression suites and record performance comparisons in PERFORMANCE.md.
