#!/usr/bin/env python3
"""Run the SQL analysis and build tables, charts, Power BI extracts and the headline summary."""
from __future__ import annotations

import json
import math
from pathlib import Path

import duckdb
import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd

from download_data import ROOT, csv_paths, verify_all

DB = ROOT / "outputs" / "bikeshare_rebalancing.duckdb"
TABLES = ROOT / "outputs" / "tables"
CHARTS = ROOT / "outputs" / "charts"
BI = ROOT / "outputs" / "bi"
SQL = ROOT / "sql"
CAPACITY = ROOT / "data" / "reference" / "station_capacity_snapshot.csv"

NAVY = "#1f4e79"
TEAL = "#2a9d8f"
RED = "#c0392b"
GOLD = "#d4a017"
GREY = "#8c8c8c"

plt.rcParams.update({"svg.hashsalt": "jersey-city-bikeshare-rebalancing-ops", "font.size": 10})

EXPORT_TABLES = [
    "dq_checks",
    "kpi_overall",
    "kpi_by_month",
    "kpi_by_rider_bike",
    "kpi_hourly_profile",
    "kpi_undocked",
    "kpi_rebalancing_monthly",
    "kpi_rebalancing_by_day_type",
    "kpi_am_peak_monthly",
    "kpi_station_imbalance",
    "kpi_priority_evaluation",
    "kpi_imbalance_pareto",
    "proposed_rebalancing_worklist",
]

# Pilot design assumptions (proposed, not observed).
PILOT_REDUCTION = 0.15  # relative reduction in weekday-AM |net flow| worth detecting
ALPHA_Z = 1.959964      # two-sided 5% significance
POWER_Z = 0.841621      # 80% power


def build_database() -> duckdb.DuckDBPyConnection:
    DB.parent.mkdir(parents=True, exist_ok=True)
    for path in (DB, DB.with_suffix(".duckdb.wal")):
        if path.exists():
            path.unlink()
    con = duckdb.connect(str(DB))
    files = [str(p) for p in csv_paths()]
    con.execute(
        """
        CREATE TABLE raw_trips AS
        SELECT * EXCLUDE (filename), parse_filename(filename) AS source_file
        FROM read_csv($files, header = true, all_varchar = true, filename = true)
        """,
        {"files": files},
    )
    con.execute(
        "CREATE TABLE ref_station_capacity AS SELECT * FROM read_csv($p, header = true)",
        {"p": str(CAPACITY)},
    )
    for sql_file in sorted(SQL.glob("*.sql")):
        con.execute(sql_file.read_text(encoding="utf-8"))
    failed = con.sql("SELECT check_name, result FROM dq_checks WHERE severity = 'critical' AND result <> 0").fetchall()
    if failed:
        raise RuntimeError(f"Critical data-quality checks failed: {failed}")
    return con


def export_tables(con: duckdb.DuckDBPyConnection) -> dict[str, pd.DataFrame]:
    TABLES.mkdir(parents=True, exist_ok=True)
    frames = {}
    for name in EXPORT_TABLES:
        order = " ORDER BY period, station_id" if name == "kpi_station_imbalance" else ""
        df = con.sql(f"SELECT * FROM {name}{order}").df()
        df.to_csv(TABLES / f"{name}.csv", index=False)
        frames[name] = df
    return frames


def pilot_sample_size(con: duckdb.DuckDBPyConnection) -> pd.DataFrame:
    """Size a within-station crossover pilot: incentive weeks vs control weeks, randomised per station.

    The outcome is a station-week's mean weekday-AM |net flow|. Because each station acts as its own
    control, the relevant variance is the week-to-week variance around each station's own mean.
    """
    weeks = con.sql("SELECT station_id, avg_am_abs_net_flow FROM pilot_station_weeks").df()
    station_mean = weeks.groupby("station_id")["avg_am_abs_net_flow"].transform("mean")
    resid = weeks["avg_am_abs_net_flow"] - station_mean
    n_obs, n_st = len(weeks), weeks["station_id"].nunique()
    within_sd = math.sqrt((resid ** 2).sum() / (n_obs - n_st))
    baseline = weeks["avg_am_abs_net_flow"].mean()
    rows = []
    for reduction in (0.10, PILOT_REDUCTION, 0.20):
        delta = baseline * reduction
        per_arm = math.ceil(2 * (ALPHA_Z + POWER_Z) ** 2 * within_sd ** 2 / delta ** 2)
        rows.append({
            "relative_reduction_pct": round(100 * reduction),
            "baseline_avg_am_abs_net_flow": round(baseline, 2),
            "within_station_weekly_sd": round(within_sd, 2),
            "detectable_difference": round(delta, 2),
            "station_weeks_per_arm": per_arm,
            "pilot_stations": n_st,
            "weeks_needed": math.ceil(2 * per_arm / n_st),
            "holdout_station_weeks_used": n_obs,
        })
    out = pd.DataFrame(rows)
    out.to_csv(TABLES / "pilot_sample_size.csv", index=False)
    return out


def export_bi(con: duckdb.DuckDBPyConnection) -> None:
    BI.mkdir(parents=True, exist_ok=True)
    con.sql(
        """
        SELECT station_id, service_date, departures, arrivals, net_flow, bike_deficit, bike_surplus,
               am_departures, am_arrivals, am_net_flow
        FROM fct_station_day ORDER BY service_date, station_id
        """
    ).df().to_csv(BI / "bi_fact_station_day.csv", index=False)
    con.sql(
        """
        SELECT s.station_id, s.station_name, s.area, s.lat, s.lng, c.capacity AS dock_capacity,
               w.priority AS worklist_priority
        FROM dim_station s
        LEFT JOIN ref_station_capacity c USING (station_id)
        LEFT JOIN proposed_rebalancing_worklist w USING (station_id)
        ORDER BY s.station_id
        """
    ).df().to_csv(BI / "bi_dim_station.csv", index=False)
    con.sql(
        """
        SELECT DISTINCT service_date AS date, month, period, day_type, ISODOW(service_date) AS iso_weekday
        FROM fct_station_day ORDER BY date
        """
    ).df().to_csv(BI / "bi_dim_date.csv", index=False)


def _save(fig, name: str) -> None:
    CHARTS.mkdir(parents=True, exist_ok=True)
    fig.tight_layout()
    fig.savefig(CHARTS / name, format="svg", metadata={"Date": None})
    plt.close(fig)


def make_charts(f: dict[str, pd.DataFrame]) -> None:
    month = f["kpi_by_month"]
    fig, ax = plt.subplots(figsize=(9, 4.2))
    ax.bar(month["month"], month["trips_per_day"], color=NAVY, label="Trips per day")
    ax.set_ylabel("Average trips per day")
    ax2 = ax.twinx()
    ax2.plot(month["month"], month["member_share_pct"], color=GOLD, marker="o", label="Member share %")
    ax2.plot(month["month"], month["ebike_share_pct"], color=TEAL, marker="s", label="E-bike share %")
    ax2.set_ylim(0, 100)
    ax2.set_ylabel("Share of trips (%)")
    ax.tick_params(axis="x", rotation=45)
    handles = ax.get_legend_handles_labels()[0] + ax2.get_legend_handles_labels()[0]
    ax.legend(handles, [h.get_label() for h in handles], loc="upper left", fontsize=8)
    ax.set_title("Monthly demand and rider mix, Dec 2025 - Nov 2026")
    _save(fig, "01_monthly_demand.svg")

    hourly = f["kpi_hourly_profile"]
    fig, ax = plt.subplots(figsize=(9, 4))
    for day_type, colour in (("weekday", NAVY), ("weekend", GOLD)):
        h = hourly[hourly["day_type"] == day_type]
        ax.plot(h["start_hour"], h["avg_trips_per_day"], marker="o", color=colour, label=day_type.title())
    ax.axvspan(7, 10, color=RED, alpha=0.08, label="Weekday AM peak window (07:00-09:59)")
    ax.set_xticks(range(0, 24, 2))
    ax.set_xlabel("Start hour")
    ax.set_ylabel("Average departures per day")
    ax.legend(fontsize=8)
    ax.set_title("Departures by hour: commuter peaks on weekdays")
    _save(fig, "02_hourly_profile.svg")

    daily = f["kpi_rebalancing_monthly"].merge(f["kpi_am_peak_monthly"], on="month")
    fig, ax = plt.subplots(figsize=(9, 4))
    ax.plot(daily["month"], daily["imbalance_ratio_pct"], marker="o", color=TEAL, label="Whole day")
    ax.plot(daily["month"], daily["am_imbalance_ratio_pct"], marker="o", color=RED, label="Weekday AM peak, 07:00-09:59")
    ax.set_ylim(0, 65)
    ax.set_ylabel("Imbalance ratio (%)")
    ax.tick_params(axis="x", rotation=45)
    ax.legend(fontsize=8)
    ax.set_title("Share of dock movements not offset at the same station")
    _save(fig, "03_imbalance_ratio_day_vs_peak.svg")

    w = f["proposed_rebalancing_worklist"].iloc[::-1]
    fig, ax = plt.subplots(figsize=(9, 5.6))
    colours = [RED if v < 0 else NAVY for v in w["avg_weekday_am_net_flow"]]
    labels = [f"{sid}  {name[:34]}" for sid, name in zip(w["station_id"], w["station_name"])]
    ax.barh(labels, w["avg_weekday_am_net_flow"], color=colours)
    ax.scatter(w["dock_capacity"] * w["avg_weekday_am_net_flow"].apply(lambda v: -1 if v < 0 else 1), labels,
               marker="|", s=200, color="black", label="Dock capacity (snapshot)")
    ax.axvline(0, color=GREY, linewidth=0.8)
    ax.set_xlabel("Average weekday AM net flow (arrivals - departures), Sep-Nov 2026")
    ax.legend(fontsize=8, loc="lower right")
    ax.set_title("Worklist: red stations empty, blue stations fill during the AM peak")
    _save(fig, "04_worklist_am_net_flow.svg")

    pe = f["kpi_priority_evaluation"]
    fig, ax = plt.subplots(figsize=(8, 4))
    x = range(len(pe))
    width = 0.27
    ax.bar([i - width for i in x], pe["capture_volume_rank_pct"], width, color=GREY, label="Busiest stations (development ranking)")
    ax.bar(list(x), pe["capture_imbalance_rank_pct"], width, color=NAVY, label="Most imbalanced stations (development ranking)")
    ax.bar([i + width for i in x], pe["capture_hindsight_pct"], width, color=TEAL, label="Hindsight upper bound")
    ax.set_xticks(list(x))
    ax.set_xticklabels([f"Top {n}" for n in pe["top_n"]])
    ax.set_ylabel("Share of holdout AM imbalance covered (%)")
    ax.set_ylim(0, 80)
    ax.legend(fontsize=8, loc="upper left")
    ax.set_title("Holdout test (Sep-Nov 2026) of station priority lists")
    _save(fig, "05_priority_holdout_capture.svg")

    fig, ax = plt.subplots(figsize=(9, 4))
    ax.bar(month["month"], month["undocked_per_1000"], color=GOLD)
    ax.set_ylabel("Trips without an end station per 1,000")
    ax.tick_params(axis="x", rotation=45)
    ax.set_title("Undocked trips by month")
    _save(fig, "06_undocked_by_month.svg")


def write_summary(con: duckdb.DuckDBPyConnection, f: dict[str, pd.DataFrame], pilot: pd.DataFrame) -> dict:
    o = f["kpi_overall"].iloc[0]
    pe = f["kpi_priority_evaluation"].set_index("top_n")
    w = f["proposed_rebalancing_worklist"]
    dq = f["dq_checks"].set_index("check_name")["result"]
    by_type = f["kpi_rebalancing_by_day_type"]
    hold_wd = by_type[(by_type.period == "holdout") & (by_type.day_type == "weekday")].iloc[0]
    am = con.sql(
        """
        SELECT period,
               ROUND(100.0 * SUM(ABS(am_net_flow)) / SUM(am_departures + am_arrivals), 2) AS am_ratio,
               ROUND(SUM(GREATEST(-am_net_flow, 0)) / COUNT(DISTINCT service_date), 1) AS am_deficit
        FROM fct_station_day WHERE day_type = 'weekday' GROUP BY period
        """
    ).df().set_index("period")
    undocked = f["kpi_undocked"].set_index("rideable_type")
    p15 = pilot[pilot.relative_reduction_pct == round(100 * PILOT_REDUCTION)].iloc[0]
    summary = {
        "source_rows": int(dq["source rows"]),
        "analysis_trips": int(o.trips),
        "days": int(o.days),
        "zero_trip_days": int(o.zero_trip_days),
        "trips_per_day": float(o.trips_per_day),
        "member_share_pct": float(o.member_share_pct),
        "ebike_share_pct": float(o.ebike_share_pct),
        "median_duration_min": float(o.median_duration_min),
        "local_stations": int(dq["local stations"]),
        "duplicate_ride_copies": int(dq["duplicate ride_id copies"]),
        "dst_negative_corrected": int(dq["negative duration (DST fall-back)"]),
        "missing_end_station": int(dq["missing end station"]),
        "undocked_per_1000_classic": float(undocked.loc["classic_bike", "undocked_per_1000"]),
        "undocked_per_1000_electric": float(undocked.loc["electric_bike", "undocked_per_1000"]),
        "holdout_weekday_daily_imbalance_pct": float(hold_wd.imbalance_ratio_pct),
        "holdout_weekday_am_imbalance_pct": float(am.loc["holdout", "am_ratio"]),
        "holdout_avg_am_bike_deficit": float(am.loc["holdout", "am_deficit"]),
        "top15_capture_imbalance_pct": float(pe.loc[15, "capture_imbalance_rank_pct"]),
        "top15_capture_volume_pct": float(pe.loc[15, "capture_volume_rank_pct"]),
        "top15_capture_hindsight_pct": float(pe.loc[15, "capture_hindsight_pct"]),
        "top15_same_direction": int(pe.loc[15, "same_direction_stations"]),
        "holdout_stations": int(pe.loc[15, "holdout_stations"]),
        "worklist_top_station": str(w.iloc[0].station_name),
        "worklist_top_am_net_flow": float(w.iloc[0].avg_weekday_am_net_flow),
        "worklist_top_capacity": int(w.iloc[0].dock_capacity),
        "worklist_over_capacity_stations": int((w.am_pressure_ratio > 1).sum()),
        "pilot_station_weeks_per_arm_15pct": int(p15.station_weeks_per_arm),
        "pilot_weeks_needed_15pct": int(p15.weeks_needed),
    }
    (TABLES / "pipeline_summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    return summary


def main() -> None:
    rows = verify_all()
    print(f"Verified {rows:,} raw rows")
    con = build_database()
    frames = export_tables(con)
    pilot = pilot_sample_size(con)
    export_bi(con)
    make_charts(frames)
    summary = write_summary(con, frames, pilot)
    con.close()
    for key, value in summary.items():
        print(f"{key}: {value}")


if __name__ == "__main__":
    main()
