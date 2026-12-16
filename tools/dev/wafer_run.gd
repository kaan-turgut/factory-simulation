extends SceneTree
## Dev helper: runs the wafer process headless from demand to pallets and prints every order.
## godot --headless --path . --script res://tools/dev/wafer_run.gd -- [code boxes]...

const API = preload("res://agent/agent_api.gd")


func _initialize() -> void:
	var api := API.new()
	if not api.line.validation_error.is_empty():
		print("invalid: ", api.line.validation_error)
		quit(1)
		return
	api.line.erp.supply_risk.enabled = false
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		args = PackedStringArray(["FG-1001", "4", "FG-2001", "4"])
	for index in range(0, args.size(), 2):
		var reply := api.handle({"cmd": "create_demand", "args": {"code": args[index], "boxes": int(args[index + 1]), "due": 7200.0}})
		if not reply.ok:
			print("demand: ", reply.error)
	print("mrp: ", api.handle({"cmd": "run_mrp"}).get("error", "ok"))
	var converted := api.handle({"cmd": "convert_all", "args": {}})
	print("converted: ", converted.get("error", ""), " failures=", converted.get("failures", []))
	api.handle({"cmd": "set_auto_release", "args": {"enabled": true}})
	var started := Time.get_ticks_msec()
	var finished := false
	for hour in 12:
		api.handle({"cmd": "advance", "args": {"seconds": 1800.0}})
		var open := 0
		for order in api.line.erp.orders.values():
			if order.status in ["Created", "Released", "In Progress"]:
				open += 1
		if open == 0:
			finished = true
			break
	var rows: Array = api.line.erp.orders.values()
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.id < b.id)
	for order in rows:
		print("%s %-14s %-7s %-11s qty %7.1f recv %7.1f start %6.0f done %6.0f %s %s" % [order.id, order.code, order.get("stage", ""),
			order.status, float(order.quantity), float(order.get("received_kg", 0.0)), float(order.get("started", -1.0)),
			float(order.get("completed", -1.0)), order.get("delay", ""), order.get("warning", "")])
	print("finished=", finished, " sim=", api.line.erp.now, " real_ms=", Time.get_ticks_msec() - started,
		" scrap=", snappedf(api.line.scrapped_kg, 0.01), " pallets=", api.line.warehouse_count())
	quit()
