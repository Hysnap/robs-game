# res://scripts/world/sky_environment_controller.gd
class_name SkyEnvironmentController
extends RefCounted

const _CalendarHelper = preload("res://systems/calendar_helper.gd")

var _world_env: WorldEnvironment = null
var _sun_light: DirectionalLight3D = null
var _profile: Dictionary = {}
var _loaded_from_manifest: bool = false

func bind_nodes(world_env: WorldEnvironment, sun_light: DirectionalLight3D) -> void:
	_world_env = world_env
	_sun_light = sun_light
	reload_profile()

func reload_profile() -> void:
	_profile = {}
	_loaded_from_manifest = false
	if ScenarioManifestManager.has_module("sky_environment"):
		var raw: Dictionary = ScenarioManifestManager.load_module("sky_environment")
		if raw is Dictionary and not raw.is_empty():
			_profile = raw
			_loaded_from_manifest = true

func get_default_hour() -> float:
	var loc: Dictionary = _profile.get("location", {})
	return float(loc.get("default_hour_of_day", 9.0))

## Snaps DirectionalLight3D and WorldEnvironment (ProceduralSkyMaterial) to the given sim_day and hour_of_day.
func apply_sim_time(sim_day: int, hour_of_day: float) -> void:
	if not _loaded_from_manifest:
		reload_profile()

	var env: Environment = _get_environment()
	var sky_mat: ProceduralSkyMaterial = _get_procedural_sky_material(env)
	if env == null and (_sun_light == null or not is_instance_valid(_sun_light)):
		return

	var wrapped_hour: float = fposmod(hour_of_day, 24.0)
	var solar_info: Dictionary = _compute_solar_state(sim_day, wrapped_hour)
	var phase_name: String = str(solar_info.get("phase", "DAY"))
	var phases: Dictionary = _profile.get("phases", {})
	var phase_cfg: Dictionary = phases.get(phase_name, phases.get("DAY", {}))
	var horizon_cfg: Dictionary = _profile.get("horizon_pull", {})
	var night_cfg: Dictionary = _profile.get("night_floor", {})

	# 1. Pull horizon down on ProceduralSkyMaterial when present
	if sky_mat != null:
		if horizon_cfg.has("sky_curve"):
			sky_mat.sky_curve = maxf(0.01, float(horizon_cfg["sky_curve"]))
		if horizon_cfg.has("ground_curve"):
			sky_mat.ground_curve = maxf(0.01, float(horizon_cfg["ground_curve"]))
		if phase_cfg.has("sky_top_color"):
			sky_mat.sky_top_color = Color(str(phase_cfg["sky_top_color"]))
		if phase_cfg.has("sky_horizon_color"):
			sky_mat.sky_horizon_color = Color(str(phase_cfg["sky_horizon_color"]))
		if phase_cfg.has("ground_horizon_color"):
			var g_hor := Color(str(phase_cfg["ground_horizon_color"]))
			var pull_ratio: float = clampf(float(horizon_cfg.get("ground_horizon_pull_ratio", 0.65)), 0.0, 1.0)
			var base_sky_hor: Color = sky_mat.sky_horizon_color
			sky_mat.ground_horizon_color = g_hor.lerp(base_sky_hor, (1.0 - pull_ratio) * 0.35)
		if phase_cfg.has("ground_bottom_color"):
			sky_mat.ground_bottom_color = Color(str(phase_cfg["ground_bottom_color"]))

	# 2. Snap Environment ambient lighting
	if env != null:
		if phase_cfg.has("ambient_light_color"):
			env.ambient_light_color = Color(str(phase_cfg["ambient_light_color"]))
		var min_amb: float = float(night_cfg.get("min_ambient_energy", 0.24))
		var target_amb: float = float(phase_cfg.get("ambient_light_energy", env.ambient_light_energy))
		env.ambient_light_energy = maxf(min_amb, target_amb)

	# 3. Snap DirectionalLight3D angle, color, and intensity
	if _sun_light != null and is_instance_valid(_sun_light):
		var is_day_side: bool = bool(solar_info.get("is_day_side", true))
		var pitch_deg: float
		var azimuth_deg: float
		var light_color: Color
		var light_energy: float

		var pitch_offset: float = float(horizon_cfg.get("horizon_pitch_offset_deg", -14.0))
		if is_day_side:
			var elev_deg: float = float(solar_info.get("elevation_deg", 25.0))
			var min_pitch: float = float(horizon_cfg.get("sun_pitch_min_deg", -28.0))
			var max_pitch: float = float(horizon_cfg.get("sun_pitch_max_deg", 68.0))
			pitch_deg = clampf(elev_deg + pitch_offset, min_pitch, max_pitch)
			azimuth_deg = float(solar_info.get("azimuth_deg", horizon_cfg.get("sun_azimuth_deg", 135.0)))
			light_color = Color(str(phase_cfg.get("sun_color", "#fff2d6")))
			light_energy = maxf(float(night_cfg.get("min_light_energy", 0.12)), float(phase_cfg.get("sun_energy", 1.1)))
		else:
			var moon_elev: float = float(night_cfg.get("moon_elevation_deg", 22.0))
			pitch_deg = clampf(moon_elev + pitch_offset, -28.0, 55.0)
			azimuth_deg = float(night_cfg.get("moon_azimuth_deg", 225.0))
			light_color = Color(str(phase_cfg.get("sun_color", night_cfg.get("moon_light_color", "#6b85b8"))))
			light_energy = maxf(float(night_cfg.get("min_light_energy", 0.12)), float(phase_cfg.get("sun_energy", 0.12)))

		_sun_light.rotation_degrees = Vector3(-absf(pitch_deg) if pitch_deg >= 0.0 else absf(pitch_deg), azimuth_deg, 0.0)
		_sun_light.light_color = light_color
		_sun_light.light_energy = light_energy

func _compute_solar_state(sim_day: int, hour_of_day: float) -> Dictionary:
	var loc: Dictionary = _profile.get("location", {})
	var lat_deg: float = float(loc.get("latitude_deg", 40.7128))
	var lon_deg: float = float(loc.get("longitude_deg", -74.006))
	var utc_offset: float = float(loc.get("utc_offset_hours", -5.0))

	var cal_date: String = _CalendarHelper.day_to_calendar_date(sim_day)
	var parts: PackedStringArray = cal_date.split("-")
	var doy: int = posmod(sim_day, 365) + 1
	if parts.size() >= 3 and parts[1].is_valid_int() and parts[2].is_valid_int():
		var m_days := [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
		var m_idx: int = clampi(int(parts[1]) - 1, 0, 11)
		doy = clampi(m_days[m_idx] + int(parts[2]), 1, 365)

	# Solar declination (radians) for day-of-year
	var gamma: float = (TAU / 365.0) * float(doy - 1)
	var decl_rad: float = deg_to_rad(23.44) * sin(gamma)
	var lat_rad: float = deg_to_rad(lat_deg)

	# Local solar time approximation (no DST shifts)
	var lon_offset_hrs: float = (lon_deg / 15.0) - utc_offset
	var solar_time_hrs: float = fposmod(hour_of_day + lon_offset_hrs, 24.0)
	var hour_angle_rad: float = deg_to_rad((solar_time_hrs - 12.0) * 15.0)

	var sin_elev: float = clampf(
		sin(lat_rad) * sin(decl_rad) + cos(lat_rad) * cos(decl_rad) * cos(hour_angle_rad),
		-1.0,
		1.0
	)
	var elev_deg: float = rad_to_deg(asin(sin_elev))

	var cos_az: float = 0.0
	var denom: float = cos(lat_rad) * maxf(0.001, cos(deg_to_rad(elev_deg)))
	if denom > 0.001:
		cos_az = clampf((sin(decl_rad) - sin(lat_rad) * sin_elev) / denom, -1.0, 1.0)
	var az_deg: float = rad_to_deg(acos(cos_az))
	if sin(hour_angle_rad) > 0.0:
		az_deg = 360.0 - az_deg

	var phase: String = "NIGHT"
	if elev_deg >= 12.0:
		phase = "DAY"
	elif elev_deg >= 0.0:
		phase = "DAWN" if hour_of_day < 12.0 else "DUSK"
	elif elev_deg >= -6.0:
		phase = "DAWN" if hour_of_day < 12.0 else "DUSK"
	elif elev_deg >= -14.0:
		phase = "TWILIGHT"
	else:
		phase = "NIGHT"

	return {
		"elevation_deg": elev_deg,
		"azimuth_deg": az_deg,
		"is_day_side": elev_deg >= -6.0,
		"phase": phase
	}

func _get_environment() -> Environment:
	if _world_env == null or not is_instance_valid(_world_env):
		return null
	return _world_env.environment

func _get_procedural_sky_material(env: Environment) -> ProceduralSkyMaterial:
	if env == null or env.sky == null:
		return null
	if env.sky.sky_material is ProceduralSkyMaterial:
		return env.sky.sky_material as ProceduralSkyMaterial
	return null