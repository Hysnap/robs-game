# res://tests/test_benchmark_city_r10.gd
extends SceneTree

const CITY_RADIUS: int = 10
const BENCH_SEED: String = "bench-r10-deferred-index"

func _initialize() -> void:
	call_deferred("_run_benchmark")

func _run_benchmark() -> void:
	await process_frame

	var gen_cfg: Dictionary = DBManager.get_city_generation_config()
	var mode: String = str(gen_cfg.get("pipeline_mode", "UNKNOWN"))
	print("\n==========================================================================")
	print("   HEADLESS BENCHMARK: RADIUS %d CITY (%s)" % [CITY_RADIUS, mode])
	print("==========================================================================")

	var mem_start_mb: float = float(OS.get_static_memory_usage()) / (1024.0 * 1024.0)

	# 1. Run full live city + society generation pipeline via shared TestSocietyFactory (force_rebuild = true)
	var ws: Dictionary = await TestSocietyFactory.create_test_world(
		CITY_RADIUS, CITY_RADIUS, BENCH_SEED, true
	)
	assert(not ws.is_empty(), "FATAL: [BenchmarkR10] TestSocietyFactory returned an empty world_state.")

	var metrics: Dictionary = TestSocietyFactory.get_last_build_metrics()
	assert(not metrics.is_empty() and not bool(metrics.get("used_cache", true)),
		"FATAL: [BenchmarkR10] Expected fresh uncached build metrics from TestSocietyFactory.")

	var district_count: int = int(metrics.get("district_count", 0))
	var streets_ms: int = int(metrics.get("streets_ms", 0))
	var districts_ms: int = int(metrics.get("districts_ms", 0))
	var soc_ms: Dictionary = metrics.get("society_stage_ms", {})
	var total_ms: int = int(metrics.get("total_ms", 0))

	var mem_end_mb: float = float(OS.get_static_memory_usage()) / (1024.0 * 1024.0)
	var mem_peak_mb: float = float(OS.get_static_memory_peak_usage()) / (1024.0 * 1024.0)

	# 2. Query Final Entity Counts from SQLite
	var counts: Array = SocietyQueries.get_audit_entity_counts(DBManager)

	print("\n==========================================================================")
	print("   BENCHMARK SUMMARY (radius=%d, mode=%s)" % [CITY_RADIUS, mode])
	print("==========================================================================")
	print("  • Districts Generated : %d" % district_count)
	print("  • Streets (Crafter)   : %d ms" % streets_ms)
	print("  • District Ingestion  : %d ms" % districts_ms)
	print("  • Society Premises    : %d ms" % int(soc_ms.get("SOCIETY_PREMISES", 0)))
	print("  • Society Citizens    : %d ms" % int(soc_ms.get("SOCIETY_CITIZENS", 0)))
	print("  • Society Dunbar      : %d ms" % int(soc_ms.get("SOCIETY_DUNBAR", 0)))
	print("  • TOTAL WALL CLOCK    : %d ms (%.2f s)" % [total_ms, float(total_ms) / 1000.0])
	print("  • RAM Start / End     : %.1f MB / %.1f MB" % [mem_start_mb, mem_end_mb])
	print("  • RAM Peak (Static)   : %.1f MB" % mem_peak_mb)
	print("  ------------------------------------------------------------------------")
	for row in counts:
		print("  • %-22s: %d" % [str(row["entity"]), int(row["count"])])
	print("==========================================================================\n")

	# 3. Clean Teardown
	DBManager.close_database()
	quit(0)