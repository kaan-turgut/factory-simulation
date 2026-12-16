# Chicoletti Van Miller

A playable 3D chocolate wafer factory built with **Godot 4.7.2** and GDScript. Run a simulation, follow carts and workers around the hall, and change settings to see where the line backs up.

**This project is a work in progress.**
## The purposes of the project are as follows:
1. **Test a game-like digital twin.** Explore whether it can help factory teams compare production strategies, measure performance, and spot bottlenecks.
2. **Evaluate AI as a production planner.** Give an AI agent control of the simulated ERP to see how well it builds efficient production plans and adapts as conditions change. Observe its decisions to identify strategies people could test and apply in real factories.

## Open and play

1. Install and open the standard edition of [Godot 4.7.2](https://godotengine.org/download/archive/4.7.2-stable/).
2. In Godot's Project Manager, choose **Import**, select this folder's `project.godot`, then choose **Import & Edit**.
3. Press **F5** or click **Run Project** in the upper-right corner of the editor. The opening page appears. Name a **new simulation instance** and choose **Create and open**, or choose **Continue** next to one you saved earlier. **Rename** changes a saved instance's name, and **Delete** removes one for good after a confirmation. The factory opens paused, with the instance name in the header.
4. Choose **20×** and open **ERP** in the bottom-right corner, or press **E**. In **Demand Management**, choose **Create demand**. For a first run, use **FG-1001**, **10 shipping boxes**, and a due time **one simulated hour** ahead. The page lists every demand with its received boxes, linked production orders and status (Open, Planned, Ordered, In production, Met, Met late or Overdue). Received boxes cover the earliest-due demand of the same product first.
5. In **Material Requirements Planning**, run MRP and enable **Proposals only**. Select each **Production proposal** and choose **Convert proposal**. Accept or edit its quantity, version, and start. This puts a planned order on **Detailed Scheduling**. Return to MRP for the next proposal. If ingredients are short, convert the relevant purchase proposal and wait for the receipt in **Procurement**.
6. Release orders as their components arrive. The sequence is **BATTER-01** and **CREAM-COC** → **BAKED-01** → **CUT-CLS** → **TEMPERED-1001** → **COATED-1001** → **FG-1001**. Release batter and cream first and click **Play simulation**. Baking starts once the first batter reaches the holding tank; each later stage can start on the first lot of its input. A released order waits for its scheduled start. To automate release, turn on **Auto Release** in the ChocoERP header and play the simulation.
7. Close ERP to follow the crew and carts. A forklift receipt puts the finished pallets in the warehouse. Select a pallet to see its SKU and order. **Dispatch one** and **Dispatch all** free warehouse slots. Use **Save** in ChocoERP before stopping a run from the editor. The **Main menu** button in the bottom bar saves the instance and returns to the opening page, after asking first.

The game defaults to a 30 FPS rendering cap and redraws the view as needed. The simulation runs on fixed quarter-second ticks.

Zoom in on the wafer room to see the baking lines' burners glow and their sheet coolers turn, the filling line's spreader, book cooler, cutter and its four packers filling crates, the enrober curtain and cooling tunnels, and the packaging lines' sealing jaws move during production. The raw-material room is at the west end of the building and measures 39 × 30 m. The finished-goods room is at the east end and measures 43 × 29 m. Both have 6 m racks and a shutter onto the main hall that opens for approaching traffic. A dedicated material handler uses a manual pallet jack to bring supplies from the raw-material room to the stations. Ingredient sacks and packaging cartons appear on the jack while their shipment is in transit. The forklift carries pallets from the palletizer out through the packaging room's wide door, along the main hall and into the finished-goods room, to one of 96 rack positions (24 ground positions on four levels).

## Controls

| Input | Action |
| --- | --- |
| Left click on a station, worker, cart, palletizing bay, or forklift | Open its inspector |
| Left click a dashboard card | Inspect that station |
| **Z** / **X** keys or **+** / **−** buttons next to **Home view** | Zoom in or out |
| Trackpad pinch or mouse wheel | Zoom over the factory view |
| Right mouse drag | Orbit around the factory |
| Middle mouse drag | Pan |
| WASD or arrow keys | Move across the hall (hold Shift to move faster) |
| Home view button or Home key | Restore the starting camera |
| Space | Play or pause |
| ERP laptop or E | Open ChocoERP |
| Esc while ERP is open | Return to the factory |
| Grid button or G | Show or hide the 1 m grid |
| Sound button or M, volume slider | Machine sounds on or off, and their volume (saved in `user://audio.cfg`) |
| Build Mode or B | Pause and open or close the layout editor |
| Left drag in Build Mode | Move equipment and release to place |
| R / Shift+R in Build Mode | Rotate clockwise / counterclockwise by 90° |
| Cmd+Z / Cmd+Shift+Z | Undo / redo a layout change on macOS. Use Ctrl on other systems. |
| Esc or × | Cancel placement or close the inspector |

Use an inspector slider, or type a number and press **Enter**. The factory starts with nine floor workers. Crew and cart counts change as soon as no order is running, or at once if the line is idle. Product packaging comes from the order's frozen specification.

## Using the factory grid

Hover over the floor to read the cell's X and Z coordinates. Select an object to see its occupied area. For fixed equipment, the solid outline marks the footprint and the dashed outline marks any additional operating clearance.

### Build Mode

1. Click **Build Mode** or press **B**. This pauses the simulation and shows the grid, occupied footprints, and reserved aisles.
2. Select and drag a station. Release on a green preview to place it. A red preview explains what blocks placement. You can also click **Move** and then click a destination. **R** rotates clockwise, **Shift+R** rotates counterclockwise, and **Esc** cancels the preview.
3. Use **Undo** or **Redo** to revisit the last 32 confirmed edits. Click **Save Layout** to reuse the arrangement. **Load Layout** reads that file, and **Default** restores the master-data positions.
4. Exit with **B**, then press **Play** to resume.

The editor waits for active production and transport jobs to finish. An occupied finished-goods warehouse can move after dispatch. Packaging, Packaging WIP, and palletizing move together to retain their connections. The raw-material and semi-finished stores and the parking bays are fixed.

Equipment can move along both floor axes. Workers, tray carts, and the material handler can take short detours from their main aisles to reach docks. Equipment stays inside its room: a footprint may not cross a room wall or stand in the main hall. On the default floor plan the east end of the wafer room's rear row (from **X 113**) is free.

**Save Layout** writes only IDs, grid cells, and orientations to `user://factory_layout.json`. On macOS this is `~/Library/Application Support/Godot/app_userdata/Chicoletti Van Miller/factory_layout.json`. A new simulation instance uses the saved layout if it validates. A saved instance keeps its own placements unless there is a newer saved layout and the instance is safe to edit. Otherwise **Load Layout** can apply it once production is idle. The ERP **Save** button also includes the current placements in the operational save.

### Defining a floor plan

The origin is the building's front-left interior corner. Grid X increases to the right, grid Z increases toward the rear, and Y is elevation. Each cell is 1 × 1 m. The default factory is 192 m wide by 72 m deep. The cart, walk, supply and forklift lanes are the `lanes` entry of the layout file, as grid Z values in the main hall; `hall` gives the hall's Z span. `reserved` lists cells that stay clear: the main hall and the staff block. `rooms` lists the walled rooms with their walls, doors and own aisle (see DEVELOPMENT.md). Change `size` in the layout file or set the **Building Cells** override on the **Factory** scene root. Leave the override at zero to use the file. The warehouse anchors follow the rear wall when a building size override is used, and the layout validator checks the resulting transport routes.

The definitions live in `master_data/factory_layout.json`. The example below has a 4 × 2 cell footprint, a height of 2.2 m, and a 90° orientation. Its rotated footprint occupies X cells 20–21 and Z cells 14–17.

```json
{
  "id": "Example", "kind": "machine",
  "cell": [20, 14], "size": [4, 2], "height": 2.2,
  "elevation": 0, "turns": 1, "clearance": [1, 2, 1, 0],
  "ports": { "outlet": [2, 1, 0] }, "movable": true
}
```

The example illustrates layout syntax. Actual work centers need an implemented machine and the ports required by their operation.

The clearance values are left, front, right, and rear in the object's unrotated orientation. Port offsets use local meters from the footprint center, with positive Z toward the rear. Both clearances and ports rotate with the object.

For conversion, `layout.grid.to_world(Vector2(20.5, 14.5))` returns the center of cell `(20, 14)` on the ground floor. `layout.grid.cell_at(world_position)` maps a world position back to its cell. Internally, rearward grid Z maps to negative Godot world Z. Workers and vehicles use continuous meter coordinates between connection points.

## ChocoERP

- **Materials and BOMs.** Twenty-one finished products ship with fictional demonstration recipes across coated and filled wafers, chewing gum and panned nuts. The material master distinguishes kilograms from eaches, consumer packs from shipping boxes, and boxes from pallets. Hierarchical BOM edits affect future planning. Executable stage BOMs must fit the physical process and preserve food mass.
- **Production Orders.** Select a manufactured material, quantity, work center, and simulated start. Use kilograms for batter, wafer and coating stock, and shipping boxes for finished goods. **Check stock** lists immediate component shortages. **Component inventory** opens the relevant stock report. **Peg supply** links an upstream order to a downstream BOM requirement. **Supply orders** opens the linked documents. Release checks physical stock and freezes the route, BOM, and technical parameters. Released orders can be cancelled before commitment. Completed orders can close.
- **MRP.** Planning nets unreserved stock, purchase receipts, scheduled stage output and firmed planned orders level by level. It creates numbered planned orders (**PLO-…**) for manufactured material and purchase requisitions for bought material, then flags exceptions. See *MRP workspace* below.
- **Inventory.** The material handler brings purchased supplies by pallet jack from **RM-WH** to the stations' staging points (**BATTER-IN** at the batter mixer, **TEMPER-IN** at the coating kitchen). Batter and tempered coating never travel by cart: they are pumped into **BATTER-TANK** (600 kg) and **COAT-TANK** (900 kg) and piped to the lines. Workers move wafer sheets, cream, fingers and coated wafers through **SFG-WH** by cart. The inventory report also shows controlled **WIP**, the packaging bay, and **FG-WH**. Goods movements link stock issues and receipts to their orders.
- **Raw-material warehouse capacity.** **RM-WH** has **90 pallet positions**: 5 high-bay racks × 3 bays × 3 storage levels × 2 pallets. Every racked material occupies whole positions, so a part-full pallet still blocks one. Pallet sizes are in the material master, for example 1,000 kg of flour or sugar, 750 kg of coating, 600 flat shipping cartons or 5,000 empty gum bottles. Water comes from a tank, empty pallets from the pallet store, and labels from shelving, so they don't use positions.
  - A delivery is put away when it arrives, as far as free positions allow. The rest waits at the dock, and the procurement list shows **At dock**. It is put away automatically once consumption frees space, and the waiting time is recorded on the PO.
  - Running the wafer and gum lines flat out for 24 hours (three shifts) takes about 82 positions, one day of every racked material, so the racks hold roughly a day of their production. The panned-nut line adds about 20 more (kernels, glaze, printed film and cartons), so a full-rate day of all three families no longer fits. The opening stock uses 84. Order too early or too much and trucks queue at the dock. Order too late and lines stop for material.
  - MRP flags requisitions and POs that will not fit when they arrive, and deliveries already waiting at the dock. The dashboard, inventory, procurement list and warehouse inspector show positions used. In 3D, the racks fill pallet by pallet: sack stacks for powders, wrapped cases for everything else.
- **Late supplier deliveries.** Each new purchase order has a 25 % chance of arriving late. When the PO is created the simulation draws whether it will be late, how late, and when the supplier announces it. Lateness is normally distributed (mean 1, standard deviation 1, in lead times, floored at 0), so a late PO arrives at *created + (1 + lateness) × lead time*. The announcement comes at *created + U(0, 0.8) × lead time*; until then the PO shows its normal expected date, and MRP and the agent plan with that date. At the announcement the expected date moves, and **Procurement** marks the PO **Late** and shows both dates. Draws come from a seed and the PO number, so a run repeats exactly. Each new instance gets its own seed; unsaved runs and tests use seed 1. Agents change the settings with `set_supply_risk` (or `supply_risk` in a scenario) and can stop on the `po_late` event.
- **Simulation instances.** Each instance is a separate saved run with its own name. A save holds the active catalog, schedules, release snapshots, actual progress, stock, reservations, pegging, in-flight logistics, purchases, and journal. Instances open paused. ChocoERP's **Save** writes the open instance, closing the game window saves it automatically, and **Main menu** in the bottom bar saves it and returns to the opening page. Saves live in `user://instances/`; on macOS that is `~/Library/Application Support/Godot/app_userdata/Chicoletti Van Miller/instances/`. A save from before instances existed is copied in once as **My factory**, and the original file is left in place. The project was renamed from Chocolate Works, which moved this folder; the opening page copies the saves, layout and settings from `app_userdata/Chocolate Works/` once and leaves that folder untouched.

**Auto Release** is off by default and saved with the simulation instance. When it is on, the running simulation releases planned orders once their immediate BOM components are physically available and unreserved. Eligible orders are considered by scheduled start, then priority. MRP proposals must still be converted into orders, and a released order waits for its scheduled start.

### MRP workspace

The MRP page works like SAP's coverage monitor and stock/requirements list.

- **Coverage list.** One line per planned material, worst exception first: lot size, safety stock, available stock, the date from which stock and firm receipts no longer cover requirements, planned orders, and the top exception. **Exceptions only** filters it. Double-click a material, or select it and click **Stock/Requirements list**.
- **Stock/requirements list.** Dated MRP elements for one material with the running available quantity: `Stock`, `IndReq` (customer demand), `DepReq` (component need of a parent order), `PrdOrd`, `POitem`, `PlOrd.` (planned order), `PurRqs` (purchase requisition). An asterisk (`PlOrd.*`, `PurRqs*`) marks a firmed order.
- **Planned orders persist.** Each MRP run regenerates unfirmed planned orders and keeps their numbers while the same requirement still needs them. **Firm / unfirm** fixes an order so MRP no longer changes it; it then counts as fixed supply. **Change planned order** edits quantity and start and firms the order. **Convert proposal** turns one into a production order or purchase order. **Convert all shown** converts everything visible, parents first, so pegging links automatically.
- **Lot sizing and safety time** come from the material master (**Edit material**): `EX` lot-for-lot, `FX` fixed lot, `PB` period lot that combines requirements within a period, plus minimum, maximum and rounding values. Safety time makes supply available that much earlier than the requirement. Finished goods stay lot-for-lot because each finished order is linked to one demand. The demo combines batter and baking needs over four simulated hours and buys flour in 25 kg steps, at least 100 kg.
- **Exception messages.** *Start date in the past* (with the earliest realistic availability), *bring forward* for receipts or linked orders that finish after they are needed, *postpone* for receipts more than 30 minutes earlier than needed, *cancel* or *excess* for unneeded supply, *finishes after the pegged order starts* for supply moved too late, *below safety stock*, and *no source*. Red is urgent, amber is a warning.

MRP plans with unlimited capacity, as SAP MRP does. Converting a planned order schedules it on real machine capacity, which can move it later. Run MRP again after converting to see the resulting exceptions.

### Stage overlap

The stages of a product run together like one line. A stage with a start quantity (`start_kg` in `scheduling.json`) can be released once that much of its manufactured input is in stock, if the rest is covered by stock plus the unreceived output of upstream orders that are already released or running. The released order claims its full quantity, draws input from stock as the upstream stage delivers it, and shows "Waiting for input carts" whenever it runs dry. Planned intervals overlap in the same way, and each stage is planned to start early enough to have its first lot when the next one begins and to finish no later than the stage it feeds.

- **Start quantities.** Baking 60 kg of batter, filling 50 kg, coating 50 kg, packing 25 kg, and gum forming, conditioning and coating 50, 100 and 70 kg. Purchased ingredients always need their full quantity. Batter mixing, cream mixing and tempering are batch stages from purchased ingredients, so they wait for their whole recipe.
- **Release and cancel.** A second order cannot claim the same output twice. The Release message says whether the first lot or the cover from released orders is missing. An upstream order that others count on cannot be cancelled until they are.
- **Switch.** `overlap.enabled` in `scheduling.json` turns it off for the whole catalog; scenarios and agents use `stage_overlap` and `set_stage_overlap`. Saved simulations from before this change keep the old rule, because their catalog has no overlap settings.
- **Details.** The order detail shows the inputs still to come from upstream. MRP and the Gantt flag a first lot that arrives after the consumer starts, or a last lot after it finishes.

### Detailed Scheduling

- Each row represents a work center from the master data. Swipe with two fingers over the chart to move left or right through time and up or down through work centers. You can also use the scrollbars, **Shift + mouse wheel** for time, or the regular wheel for work centers. Choose a time scale or click **Jump to now** to reorient the timeline.
- Filter by material or order, work center, status, and day or day range. Select a bar for the order summary, or double-click it for the order details. The thin strip under a bar shows actual start and progress. The red line shows current simulation time. A selected order draws dependency lines to visible pegged orders.
- Drag a planned bar horizontally to set its start. Drag it to another eligible row to select that machine. Green previews can be placed. Red previews show a calendar, capacity, or eligibility conflict. Released assignments stay frozen.
- A new order is scheduled in the first slot that fits on the selected center. Rescheduling an existing order requires an open interval. Estimates use the selected product/resource standard, handling allowances, and the setup required by the preceding scheduled material. Moving a draft between eligible resources recalculates its duration. Actual progress also depends on the material handler, floor crew, carts, and forklift. **Reports and Analytics** includes a schedule-adherence view with scheduled workload, actual times, wait times, and late orders.

### Alternatives and shared resources

Choose Baking Line 01 (260 kg batter/h) or Baking Line 02 (200 kg/h) for baking, and Coating Line 01 or 02 for coating; Coating Line 02 runs milk, dark and white but not hazelnut or strawberry. The batter mixer feeds both baking lines through one tank, and the coating kitchen feeds both coating lines through one set of tanks. The two baking lines and the two coating lines can work on separate orders concurrently. One SFG dock and the main cart aisle are shared.

**Routing Master** lists the stage routings; each has a single operation. Orders execute one stage with a selected work center and frozen parameters. Finished goods have a separate production version for each eligible packaging line. **Show route** highlights the selected order's assigned equipment.

## Wafer production

All ten wafer products share one process, laid out like a real wafer plant in the **wafer and cream room**:

| Stage | Equipment | Model | What happens |
| --- | --- | --- | --- |
| **batter** (BATTER-01) | Batter Mixer (WC-BAT-01) | 150 kg batch, 4 min | Flour, water, oil, lecithin, soda and salt from the BATTER-IN staging point are mixed and pumped into the 600 kg stirred **batter tank**. A batch that does not fit waits in the mixer ("Waiting for tank space"). |
| **bake** (BAKED-01) | Baking Line 01 / 02 (WC-WBL-01/02) | Inline, 260 / 200 kg batter/h, 4–4½ min in the oven | A tong oven bakes the batter pumped from the tank into flat sheets, which pass a sheet cooler. Half the batter mass leaves as water vapour (yield 0.5, posted as scrap). Carts take the cooled sheets to SFG-WH. |
| **cream** (CREAM-VAN/HAZ/COC) | Cream Mixer (WC-CRM-01) | 55 kg batch | Unchanged: the mixed cream is carted to SFG-WH. |
| **fill** (CUT-…) | Filling Line (WC-FIL-01) | Inline, 520 kg/h (mini bites 480) | The spreader layers sheets and cream into books, the book cooler sets the cream, and the cutter makes 20 g fingers or 5 g bites. Four packers, two a side, put them into 7.5 kg crates; full crates are stacked at the end of the line (24 crates). A cart is called at 80 % and takes six crates; if the stacks fill up, the line stops. Edge trim (6 %, 8 % for bites) is scrap; there is no rework. |
| **temper** (TEMPERED-…) | Coating Kitchen (WC-TMP-01) | 100 kg batch, 5 min | Coating blocks from the TEMPER-IN staging point are melted and tempered, then pumped into the 900 kg heated **coating tanks**. |
| **coat** (COATED-…) | Coating Line 01 / 02 (WC-COL-01/02) | Inline, 300–420 kg/h, 7½ min | The enrober coats the fingers with chocolate piped from the kitchen; the cooling tunnel sets it. Four packers lay the bars in 7.5 kg pans and slide them into two rack trolleys (16 pans); a cart is called at 13 pans and takes six to SFG-WH. The line stops when both trolleys are full. |
| **pack** | Packaging Line 01 / 02 | Cartons/h | As before. |

Inline lines (`line` model) have a feed rate, a hold-up (`internal_kg`) and a residence time: the first product leaves one residence time after the feed starts, then output follows the feed. Batter and tempered coating are never carried by cart.

| Product | Filling | Coating | Packaging |
| --- | --- | --- | --- |
| FG-1001…1005 Classic Milk, Dark, White, Hazelnut and Strawberry Chocolate Wafer | Cocoa cream (CUT-CLS) | Milk, dark, white, hazelnut, strawberry | Line 01 or 02 |
| FG-2001 Milk Chocolate Vanilla Cream Wafer | Vanilla cream | Milk | Line 01 or 02 |
| FG-2002 Dark Chocolate Hazelnut Cream Wafer | Hazelnut cream | Dark | Line 01 or 02 |
| FG-2003 White Chocolate Cocoa Cream Wafer | Cocoa cream | White | Line 01 or 02 |
| FG-2004 Vanilla Cream Wafer — Uncoated | Vanilla cream | none | Line 01 or 02 |
| FG-2005 Mini Hazelnut Wafer Bites | Hazelnut cream, mini cut | none | Line 02 |

In **Demand Management**, choose **Load example demands** to add 48 cartons of FG-2001, 60 of FG-2004 and 120 of FG-2002. For a shorter run, create demand for four cartons of **FG-2001** instead. Run MRP, convert the proposals, and turn on **Auto Release**.

Filled wafers use four coated fingers or five uncoated fingers per 100 g pack. A 50 g mini pouch holds ten bites. ERP tracks retail film in wrapper equivalents and consumes it with each completed shipping carton.

The baking line, batter mixer, book cooler and coating kitchen are modelled in Blender by `tools/blender/build_wafer_line.py` (output in `assets/wafer_line/`); the spreader, cutter, enrober and cooling tunnel reuse the procedural models. The old extruder, ovens, mezzanine and standalone machines are no longer on the floor plan, but their model code and assets are kept for later use.

## Chewing gum production

The gum hall behind the wafer lines has nine machines: a Z-blade **Gum Mixer**, a **Gum Sheeter** (pre-extruder, sizing rollers, dusting and scoring), a **Fruit Gum Former** (rope sizer and rotary fruit die), a **Gum Conditioning** tunnel, three rotating **Coating Pans**, a **Wallet Packer** and a **Bottle Filler**. Kids' fruit gum is packed in 50 g pouches on Packaging Line 02. In **Material Requirements Planning**, the example loader also adds three gum demands.

| Product | Gum mass | Shape and shell | Packaging |
| --- | --- | --- | --- |
| FG-3001 Fresh Spearmint Sugar-Free Gum | Gum base, maltitol, glycerin, spearmint aroma | Pellets, maltitol shell | Wallet, 10 pellets (Wallet Packer) |
| FG-3002 Intense Peppermint Sugar-Free Gum | Gum base, maltitol, glycerin, peppermint aroma | Pellets, maltitol shell | Wallet (Wallet Packer) |
| FG-3003 Xylitol Peppermint Gum | Gum base, xylitol, glycerin, peppermint aroma | Pellets, xylitol shell | 60 g bottle (Bottle Filler) |
| FG-3004 Xylitol Watermelon Gum | Gum base, xylitol, glycerin, watermelon aroma | Pellets, pink xylitol shell | 60 g bottle (Bottle Filler) |
| FG-3005 Fruity Friends Strawberry Gum | Gum base, sugar, sorbitol, glucose syrup, strawberry aroma, red colour | Strawberry shapes, red sugar shell | Kids pouch (Line 02) |
| FG-3006 Fruity Friends Orange Gum | As above with orange aroma and colour | Orange shapes, orange sugar shell | Kids pouch (Line 02) |
| FG-3007 Fruity Friends Green Apple Gum | As above with apple aroma and green colour | Apple shapes, green sugar shell | Kids pouch (Line 02) |

Each product has five independent stage orders: **mass** (Gum Mixer batch from staged ingredients), **cores** (Sheeter or Fruit Former), **conditioning** (residence in the tunnel), **coating** (a pan batch that charges conditioned centres from a cart plus syrup and polishing wax from the syrup station between the pans) and **packing**. Any of the three pans can coat any product. Switching a pan or a stage from sugar to sugar-free products adds a cleaning changeover.

Purchased gum inputs are gum base, maltitol, xylitol, sorbitol, glucose syrup, glycerin, six aromas, three natural colours, three coating syrups, carnauba wax, wallet blisters, bottles, kids pouches, cartons and labels. Demonstration timings are short: a 5-minute mix, a 4-minute conditioning residence and a 7-minute pan batch.

## Panned nuts and dragées

Roasted kernels are coated in the same three **Coating Pans** as the gum, so the two families compete for them. A **Nut Roaster** (hot-air drum, cooling sieve with stirring arms, sack-tipping station and bucket elevator) stands in the gum and nut room, and a **Pouch Packer** (14-head weigher on a mezzanine over a vertical form-fill-seal machine) in the packaging room. The example loader also adds three nut demands.

| Product | Roast | Pan coating | Packaging |
| --- | --- | --- | --- |
| FG-4001 Golden Grove Milk Chocolate Hazelnuts | Hazelnut kernels | Milk chocolate, gum arabic and shellac glaze | 150 g stand-up pouch, 24 per carton |
| FG-4002 Golden Grove Dark Chocolate Almonds | Almond kernels | Dark chocolate, glaze | 150 g stand-up pouch, 24 per carton |
| FG-4003 Rainbow Rollers Candy-Coated Chocolate Peanuts | Blanched peanuts | Milk chocolate, coloured sugar shell, wax | 200 g pillow bag, 20 per carton |
| FG-4004 Chicoletti Confetti Pastel Sugared Almonds | Almond kernels | Pastel sugar shell, wax | 200 g stand-up pouch, 20 per carton |

Each product has three stage orders: **roast** (a 60 kg batch from kernel sacks staged at the roaster), **pan coating** (any of the three pans) and **packing** on the Pouch Packer. The chocolate is the same milk and dark coating the enrobers use. Every nut material is in the `nuts` cleaning group: after nuts, any other product on the same equipment needs a 20-minute allergen clean-down (`NUT-ALLERGEN` in `changeovers.json`), so running gum after nuts on a pan costs time. Kernels come from **Karadeniz Kernel Trading** in 50 kg jute sacks, 1,000 kg per pallet; each product has its own printed film, carton and label.

The pouch prints, carton art and machine nameplates are drawn by `tools/nuts/build_nut_art.py` and `tools/cartons/build_cartons.py`; the roaster, packer, pouches and pieces are modelled from scratch by `tools/blender/build_nut_line.py` (Blender 5.3). Edit the scripts, not the generated files.

### Production standards

Open **Production Standards** to compare work centers by product, material, operation, or family. **Detailed Scheduling** and order details show the selected standard, planned setup and duration, and actual progress. The machine inspector lets you set **Operating Rate Factor** from 50% to 120%. It affects execution while the planned duration uses the standard. Effective rates respect work center design limits.

| Model | Processing time before setup and transfer allowance |
| --- | --- |
| Continuous | Kilograms divided by the standard kg/hour, or pieces divided by pieces/hour using the material's kg per piece |
| Packaging | Cartons divided by cartons/hour. Physical flow uses cartons/hour × kg per carton |
| Batch | Number of batches × (cycle + loading + unloading). Batch count uses input mass and standard batch capacity. Lots must meet the minimum batch |
| Line | Kilograms divided by the standard feed rate, plus one residence time for the first output |
| Cooling | Quantity divided by the lower of standard throughput and capacity-derived throughput, plus minimum residence time |

The fictional cleaning rules add setup between materials. A hazelnut-to-plain transition can require extra cleaning on a shared work center.

Baking receives 1 kg of baked sheet for every 2 kg of batter; the journal records the difference as evaporated water under yield loss. Cutting trim is recorded the same way. The coating line's tunnel holds coated wafers for 7½ minutes. Estimates add a handling allowance per stage (and per batch for batch stages) for the default layout and crew. Queues, a changed layout, and dispatch delays affect actual completion.

## Editing master data

- `materials.json`, `products.json`, and `boms.json` define the material IDs, product specs, opening balances, and multilevel recipes. An optional `planning` object on a material sets MRP lot sizing and safety time: `lot_size` (`EX`, `FX` or `PB`), `fixed_lot`, `period_seconds`, `min_lot`, `max_lot`, `rounding` and `safety_time` (simulated seconds). Carton mass and pallet mass derive from product specs. Each finished BOM uses one carton as its base and includes retail film, one carton and label, and the pallet allocation. Packaging with `packaging_role` set to `retail_wrap` uses one unit per consumer pack.
- `routings.json` lists operation numbers and work center references. `work_centers.json` holds equipment IDs, capabilities, availability, and design limits. `production_versions.json` ties each SKU to a BOM version and routing version with lot and date limits. Dates are simulated seconds from the simulation start. A zero `valid_to` means open-ended.
- `production_standards.json` holds native rates, batch parameters, residence limits, and yield by material, operation, and work center. Optional routing or production version references narrow applicability. `changeovers.json` defines cleaning and setup. `planning_examples.json` contains the example demand.
- `storage_capacity.json` also limits the shared semi-finished store (`SFG-WH`, 2000 kg). Every intermediate (wafer sheets, cream, cut fingers, coated wafers, gum masses, centres and pellets, roasted kernels and panned nuts) waits there between stages. When it is full, stages that bring new material in (cream and gum mixing) keep their loaded cart at the machine and show "Waiting for SFG space", so a full store backs up the line. Stages that take their input from the store (baking, filling, coating, later gum stages) always return their output, since holding them back could only lock the line up; they can take it about one cart over the limit. The SFG store room holds pallet racks, shelving and floor bays that fill by kind of stock. Batter and tempered coating are in their own tanks (`BATTER-TANK` 600 kg, `COAT-TANK` 900 kg, also in `storage_capacity.json`), not in SFG-WH.
- `scheduling.json` defines stage-to-material and work-center eligibility, handling estimates, and simulated daily availability intervals. The shipped calendar is 24/7.
- `process_time_buffer` in `scheduling.json` (default 0.3) stretches the machine time of every planned order by that share, so ERP plans are conservative: the rate standards leave out cart handling, feeding and waiting for upstream lots. It affects planning only (MRP lead times, planned start and finish, first-lot timing), never how fast equipment runs. Scenarios can set `process_time_buffer`. Saved simulations gain it on load; their existing orders keep their dates.
- `factory_layout.json` contains positions, footprints, ports, and the packaging WIP receiving bay. `storage_locations.json`, `suppliers.json`, and `simulation_defaults.json` contain locations, supplier offers, and operating defaults. `storage_capacity.json` sets the raw-material warehouse's pallet positions. Every purchased material in `materials.json` has a `storage` type (`rack`, `tank`, `pallet_store` or `shelf`), and racked ones a `pallet_qty` in their base unit.

Keep existing identifiers stable. To add an alternative, add a routing using supported operations and existing centers. Add a production version with the matching routing and BOM version numbers. Use **Reload Standards** to read edited rate and cleaning files into a running simulation instance. Start a new instance for changes to other master-data files. Released orders keep their snapshots. A validation error reports the offending file and, where available, the record and field.

Saved simulation instances preserve their active catalog and layout along with frozen orders. Saves made before the wafer process was rebuilt (save version 10 and earlier) cannot be opened. **Continue** on one starts a fresh unsaved run instead, with a message saying the instance is outdated; delete it on the opening page and create a new one. The file itself is left untouched. To try edited files without touching any saved instance, start an unsaved run from the project directory:

```sh
godot --path . -- --new-instance
```

This skips the opening page, starts from the current JSON, and saves nothing on close. A new instance created on the opening page also starts from the current JSON. Exported builds can load a complete editable `master_data` folder beside the executable or macOS app bundle. Include `master_data/*.json` in Godot’s export filters to ship the built-in files.

## Factory layout

The standard layout (plan `zones-v1`) is a long 192 × 72 m building. A 12 m main transfer hall runs its full length; the carts, the material handler, the forklift and the crew travel in it, and every room opens onto it through doors. Material flows from left to right: raw material comes in at the west end and pallets leave at the east end.

- **Rear row (behind the hall):** the raw-material store (39 × 30 m); the **wafer and cream room** (84 × 30 m: rear row batter mixer, Baking Line 01 and 02, the coating kitchen and the cream mixer; front row filling line and Coating Line 01 and 02); the **gum and nut room** (68 × 30 m: gum mixer, sheeter, fruit former, conditioning, the three coating pans and the nut roaster, with its north half free).
- **Front row (towards the car park):** the **staff block** (production office, canteen, QC lab, maintenance workshop, changing and hygiene room opening onto the hall, and a reception lobby); the **SFG store room** (28 × 30 m) with the semi-finished stock hub; the **packaging room** (64 × 30 m: Packaging Line 01 with its carton conveyor and palletizing bays, Packaging Line 02, the wallet packer, the bottle filler and the pouch packer, with room for more lines); the finished-goods store (43 × 29 m).
- **Inside each process room** the machines face a room aisle from both sides, like the old production aisle. Carts and people use that aisle and the nearest door that suits their whole trip.
- **Cart parking** is on the front edge of the main hall beside the SFG store's door, because every stage hands its output to the SFG store and collects its input there.
- **The forklift** takes pallets out of the packaging room through its 4 m door, along the hall's forklift lane and into the finished-goods store.

Rooms have 6.4 m insulated panel walls. Walls between the camera and what it looks at drop to a low stub, like the outer walls' cutaway. Green walkways link the areas. Yellow lines mark each machine's operating clearance, and boards above the rows name each department. Compressed air, cooling water and insulated hot-water pipes run on wall brackets with branch drops to valve stations. On the older aisle plan, loose cartons lie around the packing and storage areas; the zoned building is kept tidy. Workers and vehicles keep their own routes; the markings and furniture are visual only and are left out wherever they would sit on a route or a machine.

A saved simulation instance keeps its own floor plan. The older 120 × 75 m aisle plan (`master_data/factory_layout_aisle.json`) and the original 120 × 100 m plan (`master_data/factory_layout_legacy.json`) are still in the project for tests, but they were drawn for the old wafer machines and no current save uses them.

## How the factory works

| Stage | What happens |
| --- | --- |
| Batter mixing | The material handler stages ingredients at BATTER-IN by pallet jack. Each batch is pumped into the batter tank. |
| Baking | The baking line draws batter from the tank at its feed rate. A worker takes the cooled sheets from the sheet cooler to SFG-WH by cart. |
| Cream mixing | The material handler brings ingredients to the mixer. A floor worker loads each batch, and a worker carts the mixed cream to SFG-WH. |
| Filling and cutting | Carts bring sheets and cream from SFG-WH to the filling line's infeed. Packers fill crates at the outfeed; a cart is called when the crate stacks are 80 % full and takes six crates back. |
| Tempering | The material handler stages coating blocks at TEMPER-IN. Each melt is pumped into the coating tanks. |
| Coating | Carts bring fingers to the coating line; the enrober takes chocolate from the tanks. Coated, cooled wafers go back to SFG-WH by cart. |
| Packaging and pallets | Line 01 receives carts through **Packaging WIP** and feeds palletizing by conveyor. Line 02 sends boxed wafers to the same palletizing area by worker cart. |
| Forklift and warehouse | The forklift reserves an open storage slot, drives to the pallet, picks it up, and unloads. The warehouse receipt completes the finished order. Full storage delays the order and may block packaging. |

### Crew speed

The crew speeds are normal unladen walking: **1.4 m/s** (5 km/h) for the floor crew and the material handler. Load slows people down by the mass they move, so a sack in both arms (25 kg) is about 1.1 m/s, a loaded wafer cart about 1.0 m/s and a loaded pallet jack about 0.85 m/s. The floor speed is editable in the crew inspector, and the slowdown applies on top of it. A worker's stride animation follows the speed they actually move at. The forklift drives at 4.2 m/s.

The default floor crew has nine workers, four wafer carts of 45 kg and four coated carts of 24 kg. The classic wafers use 100 g consumer packs, 50 packs per 5 kg shipping box, and eight boxes per 40 kg full pallet. Packaging WIP starts at 60 kg. Select **Packaging WIP** to change capacity, inspect its receiving dock, or open the **PACK-WIP** inventory in ChocoERP.

Production rates use kilograms, pieces, or cartons per simulated hour, or timed batch cycles. The engine advances in fixed quarter-second ticks, including travel and handling. Ingredient supply comes from opening stock and purchasing. Coating adds the actual chocolate consumed. Any standard yield loss is recorded as scrap. The mass ledger includes material in sacks being carried, the tanks, every line's hold-up, buffer and cart, partial cartons, pallets on the floor and forklift, and dispatched stock.

Capacity reductions must cover current stock and any incoming reservations. Movement speeds can change while the simulation runs. Technical settings on an idle work center apply to future releases. Released orders keep the parameters they reserved. The forklift uses marked waypoints, and cart moves reserve the shared aisle one at a time. People use fixed pedestrian approaches and can pass one another.

### Day and night

The simulation clock is a time of day: **every run starts at 08:00 on day 1**, and the **TIME OF DAY** card in the top bar shows the clock with the day under it. ERP dates read the same way (`D1 08:00:00`; day 2 begins at midnight, so day 1 is 16 hours long). Wherever the ERP asks for a start time, type `D2 10:30`, or `10:30` for the next 10:30; a plain number is still read as minutes since the run started. Work-center calendars in `scheduling.json` are times of day too. The light follows this clock, not your wall clock, so a new run starts in morning light. Over each simulated 24 hours the sun rises at about 05:15, crosses the sky and sets at about 19:45; dawn and dusk are warm, and at night the sky goes dark blue. At night the hall is lit by an even, cool white light like fluorescent fittings, while the grounds outside go dark apart from the street lights and the lit gatehouse windows. The cycle stops when the simulation is paused and runs 60 times faster at 60×. It changes nothing in production. The colours, times and brightness are one table at the top of `world/day_night.gd`.

## AI planning agent (headless)

An AI agent can plan and run the factory without the game window and without clicking through the ERP. It calls the same ERP functions as the terminal buttons, so it plays by the same rules as a human planner.

- `agent/agent_api.gd` turns JSON commands into ERP actions and returns compact observations: status, stock, orders, demands, the schedule, work-center time breakdowns, MRP proposals and a score.
- `agent/work_center_monitor.gd` records how long each work center spends working, in setup, starved, blocked (for example waiting for tank space), or without work. These shares are the main evidence for bottleneck analysis. It only reads simulation state.
- `agent/server.gd` serves those commands as one JSON object per line over TCP on 127.0.0.1.
- `agent/mcp_bridge.py` starts the server and exposes each command as an MCP tool named `factory_<command>`. It needs only Python 3 and has no packages to install.
- `scenarios/*.json` set up a simulation run: demands, stock adjustments, operating factors (50–120%), MRP `planning` settings per material, `raw_warehouse_positions`, auto-release and a horizon. `evaluator_notes` is never returned to the agent, but an agent with file access could read it. For blind tests, keep scenarios with answers outside the agent's reach.

MRP commands mirror the MRP workspace: `run_mrp` returns numbered planned orders, exceptions and coverage, `mrp_material` returns one material's stock/requirements list, and `convert_all`, `firm_planned_order`, `change_planned_order` and `set_planning` act on them.

**Agents do not control time.** Whenever agents are connected, through the headless server or the visible game, time runs on its own at 5 simulated seconds per real second (`AgentAPI.AGENT_SPEED`). It never pauses, and a 12-hour run takes 2.4 real hours. The factory keeps moving while an agent thinks, as a real one would. Agents are not offered `advance`, `run_until`, `snapshot`, `restore` or `load_scenario`, and the server refuses them if sent. You choose the scenario when you start the server or the game (`--scenario`). Agents see what happened with `events`, which takes a `since` time and returns releases, starts, completions, received and late purchases (`po_late`), met demands and missed due dates. Late supplier deliveries are still drawn from a seed (`set_supply_risk`). Runs do not repeat exactly, though, because the agents' thinking time decides when their actions land.

Tests and dev tools that build `AgentAPI` directly keep the old unlocked clock: `advance` and `run_until` simulate instantly and deterministically, and `snapshot`/`restore` allow what-if replays.

**With Claude Code.** `.mcp.json` registers the bridge as the `chicoletti-van-miller` server. To start a scenario, add `"--scenario", "res://scenarios/constrained_12h.json"` to its `args`. Open Claude Code in this folder, approve the server, and ask, for example: *Plan the run, watch it, and report the bottlenecks with evidence and recommendations.* Set `GODOT_BIN` if Godot is not in `/Applications`.

**Without MCP.** Start the server and send lines with any language:

```sh
godot --headless --path . --script res://agent/server.gd -- --port 8765 --scenario res://scenarios/filled_wafer_12h.json
```

```json
{"cmd": "run_mrp", "args": {}}
{"cmd": "events", "args": {"since": 600}}
```

The clock starts when the server prints `AGENT_SERVER_READY`. Send `{"cmd": "describe"}` for the command list and the clock, and `{"cmd": "shutdown"}` to stop. `python3 agent/mcp_bridge.py --connect 8765` attaches the MCP bridge to a server that is already running.

**Watch the agent live.** Start the game with an agent port and point the bridge at it:

```sh
godot --path . -- --agent-port 8765 --scenario res://scenarios/filled_wafer_12h.json
```

```sh
python3 agent/mcp_bridge.py --connect 8765
```

In Claude Code, change the `chicoletti-van-miller` entry in `.mcp.json` to `"args": ["agent/mcp_bridge.py", "--connect", "8765"]`, start the game first, then start the agent. The agent then plans the simulation you are looking at, and the ERP terminal shows its orders as it creates them.

- The game plays at 5× from the moment the link opens. Play, Pause, the speed buttons, Space, the ERP's pause button and Build Mode (which pauses) are disabled. You can still move the camera, inspect machines and open ERP. Your own ERP actions change the same simulation the agents are running.
- Without `--scenario`, the game starts the default fresh run.
- With an agent port open, the game skips the opening page and runs an unsaved simulation, and closing the window saves nothing, so an agent never overwrites your instances. To keep its run, the agent calls `save_instance` with a name; the run then appears on the opening page, ready to continue.

Current limits: the agent controls planning, purchasing and release. It cannot edit the layout, crews or master data. The simulation has no breakdowns or random variability yet.

## Project structure

| Path | Responsibility |
| --- | --- |
| `scenes/factory.tscn`, `scenes/factory.gd` | F5 entry point and coordination |
| `layout/` | Meter grid, station definitions, connection points, and placement validation |
| `simulation/` | Clock, physical buffers, worker and forklift tasks |
| `erp/` | Catalog, validation, reservations, inventory ledger, orders, MRP, and snapshots |
| `master_data/` | Editable JSON master definitions and initial floor plan |
| `world/` | Primitive models, motion interpolation, camera, and picking |
| `assets/characters/` | Worker models and animations (free CC0 assets, see `CREDITS.md`) |
| `assets/wafer_line/` | Batter mixer, baking line, book cooler and coating kitchen (original, built in Blender) |
| `assets/nuts/` | Nut roaster, pouch packer, retail pouches and panned pieces (original, built in Blender) and their prints |
| `tools/blender/` | Blender scripts that build the worker models, prop sets, the wafer line and the nut line models |
| `tools/nuts/`, `tools/cartons/` | Pouch prints, nameplates and shipping-carton art |
| `ui/` | ChocoERP, overview, transport controls, and context-sensitive inspector |
| `agent/` | Headless JSON and MCP interface for AI planning agents |
| `scenarios/` | Planning scenarios for agent runs |
| `tests/` | Simulation scenarios and scene interaction checks |

## Validate the project

Run these commands from the project folder with the Godot executable on your PATH.

```sh
godot --headless --path . --editor --import --quit
godot --headless --path . --script res://tests/factory_grid_test.gd
godot --headless --path . --script res://tests/wafer_line_test.gd
godot --headless --path . --script res://tests/factory_scene_test.gd
godot --headless --path . --script res://tests/erp_integration_test.gd
godot --headless --path . --script res://tests/erp_scene_test.gd
godot --headless --path . --script res://tests/routing_integration_test.gd
godot --headless --path . --script res://tests/layout_editor_test.gd
godot --headless --path . --script res://tests/detailed_scheduling_test.gd
godot --headless --path . --script res://tests/product_standards_test.gd
godot --headless --path . --script res://tests/agent_api_test.gd
godot --headless --path . --script res://tests/mrp_planning_test.gd
godot --headless --path . --script res://tests/gum_line_test.gd
godot --headless --path . --script res://tests/nut_line_test.gd
godot --headless --path . --script res://tests/worker_pace_test.gd
godot --headless --path . --script res://tests/raw_warehouse_test.gd
godot --headless --path . --script res://tests/instances_test.gd
godot --headless --path . --script res://tests/floor_plan_test.gd
godot --headless --path . --script res://tests/stage_overlap_test.gd
godot --headless --path . --script res://tests/supply_risk_test.gd
godot --headless --path . --script res://tests/sfg_capacity_test.gd
godot --headless --path . --script res://tests/machine_audio_test.gd
```

On macOS, if Godot is installed in Applications, replace `godot` with `/Applications/Godot.app/Contents/MacOS/Godot`.
