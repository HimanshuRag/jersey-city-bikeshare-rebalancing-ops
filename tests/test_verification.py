"""Verify headline numbers, data quality, documents and README claims against pipeline outputs.

Run after scripts/run_pipeline.py. The independent checks recompute key figures from the raw CSV
files with pandas, without using the SQL logic.
"""
from __future__ import annotations

import csv
import json
import re
import xml.etree.ElementTree as ET
from pathlib import Path

import pandas as pd
import pytest

ROOT = Path(__file__).resolve().parents[1]
TABLES = ROOT / "outputs" / "tables"
README = (ROOT / "README.md").read_text(encoding="utf-8")
SUMMARY = json.loads((TABLES / "pipeline_summary.json").read_text(encoding="utf-8"))
RAW = sorted((ROOT / "data" / "raw").glob("JC-*-citibike-tripdata.csv"))


def table(name: str) -> pd.DataFrame:
    return pd.read_csv(TABLES / f"{name}.csv")


@pytest.fixture(scope="module")
def raw() -> pd.DataFrame:
    if len(RAW) != 12:
        pytest.skip("raw data not downloaded; run scripts/download_data.py")
    frames = [pd.read_csv(p, dtype=str).assign(source_file=p.name) for p in RAW]
    df = pd.concat(frames, ignore_index=True)
    df["started_at"] = pd.to_datetime(df["started_at"])
    df["ended_at"] = pd.to_datetime(df["ended_at"])
    return df


# --- Headline numbers -------------------------------------------------------------------------

def test_headline_summary_values():
    expected = {
        "source_rows": 987285,
        "analysis_trips": 987265,
        "days": 365,
        "zero_trip_days": 1,
        "trips_per_day": 2704.8,
        "member_share_pct": 75.86,
        "ebike_share_pct": 63.12,
        "local_stations": 114,
        "duplicate_ride_copies": 18,
        "dst_negative_corrected": 18,
        "holdout_weekday_daily_imbalance_pct": 5.21,
        "holdout_weekday_am_imbalance_pct": 47.18,
        "holdout_avg_am_bike_deficit": 321.3,
        "top15_capture_imbalance_pct": 43.55,
        "top15_capture_volume_pct": 40.98,
        "top15_same_direction": 15,
        "worklist_top_station": "Grove St PATH",
        "worklist_top_am_net_flow": 68.75,
        "worklist_top_capacity": 42,
        "worklist_over_capacity_stations": 2,
        "pilot_station_weeks_per_arm_15pct": 50,
        "pilot_weeks_needed_15pct": 7,
    }
    for key, value in expected.items():
        assert SUMMARY[key] == value, key


def test_critical_dq_checks_pass():
    dq = table("dq_checks")
    critical = dq[dq["severity"] == "critical"]
    assert len(critical) >= 3
    assert (critical["result"] == 0).all()


def test_trip_reconciliation():
    dq = table("dq_checks").set_index("check_name")["result"]
    assert dq["source rows"] - dq["duplicate ride_id copies"] - dq["started before analysis window"] \
        - dq["started after analysis window"] == dq["analysis trips"]
    assert table("kpi_by_month")["trips"].sum() == dq["analysis trips"]
    assert table("kpi_by_rider_bike")["trips"].sum() == dq["analysis trips"]


def test_priority_imbalance_beats_volume_and_respects_bound():
    pe = table("kpi_priority_evaluation")
    assert (pe["capture_imbalance_rank_pct"] >= pe["capture_volume_rank_pct"]).all()
    assert (pe["capture_imbalance_rank_pct"] <= pe["capture_hindsight_pct"]).all()


def test_worklist_rules():
    w = table("proposed_rebalancing_worklist")
    assert len(w) == 15
    assert w["avg_weekday_am_abs_net_flow"].is_monotonic_decreasing
    over = w[w["am_pressure_ratio"] > 1]
    assert set(over["proposed_am_action"]) == {"Empty by 07:00 and add a mid-peak collection or dock valet"}
    stock = w[(w["avg_weekday_am_net_flow"] < 0) & (w["am_pressure_ratio"] <= 1)]
    assert stock["proposed_am_action"].str.startswith("Stock about").all()


# --- Independent recomputation from raw files (pandas, not SQL) -------------------------------

def test_independent_trip_counts(raw):
    assert len(raw) == SUMMARY["source_rows"]
    assert raw["ride_id"].duplicated().sum() == SUMMARY["duplicate_ride_copies"]
    uniq = raw.drop_duplicates("ride_id")
    window = uniq[(uniq["started_at"] >= "2025-12-01") & (uniq["started_at"] < "2026-12-01")]
    assert len(window) == SUMMARY["analysis_trips"]
    assert round(100 * (window["member_casual"] == "member").mean(), 2) == SUMMARY["member_share_pct"]
    negative = window[window["ended_at"] < window["started_at"]]
    assert len(negative) == SUMMARY["dst_negative_corrected"]
    assert (negative["started_at"].dt.strftime("%Y-%m-%d %H") == "2026-11-01 01").all()


def test_independent_am_peak_imbalance(raw):
    uniq = raw.drop_duplicates("ride_id")
    t = uniq[(uniq["started_at"] >= "2026-09-01") & (uniq["started_at"] < "2026-12-01")]
    local = r"^(JC|HB)"
    dep = t[t["start_station_id"].fillna("").str.match(local)
            & (t["started_at"].dt.day_of_week < 5) & t["started_at"].dt.hour.between(7, 9)]
    arr = uniq[uniq["end_station_id"].fillna("").str.match(local)
               & (uniq["ended_at"] >= "2026-09-01") & (uniq["ended_at"] < "2026-12-01")
               & (uniq["ended_at"].dt.day_of_week < 5) & uniq["ended_at"].dt.hour.between(7, 9)]
    d = dep.groupby([dep["start_station_id"], dep["started_at"].dt.date]).size()
    a = arr.groupby([arr["end_station_id"], arr["ended_at"].dt.date]).size()
    d.index.names = a.index.names = ["station", "date"]
    flows = pd.concat([d.rename("dep"), a.rename("arr")], axis=1).fillna(0)
    ratio = 100 * (flows["arr"] - flows["dep"]).abs().sum() / (flows["dep"] + flows["arr"]).sum()
    assert round(ratio, 2) == SUMMARY["holdout_weekday_am_imbalance_pct"]
    grove = flows.xs("JC115", level="station")
    weekdays = pd.bdate_range("2026-09-01", "2026-11-30")
    grove = grove.reindex(weekdays.date, fill_value=0)
    assert round((grove["arr"] - grove["dep"]).mean(), 2) == SUMMARY["worklist_top_am_net_flow"]


# --- README and documents ---------------------------------------------------------------------

def _output_numbers() -> set[float]:
    values: set[float] = set()
    for path in TABLES.glob("*.csv"):
        with path.open(encoding="utf-8") as fh:
            for row in csv.reader(fh):
                for cell in row:
                    try:
                        values.add(round(float(cell), 2))
                    except ValueError:
                        pass
    for value in SUMMARY.values():
        if isinstance(value, (int, float)):
            values.add(round(float(value), 2))
    return values


def test_every_bold_readme_number_comes_from_outputs():
    numbers = _output_numbers()
    bold = re.findall(r"\*\*([+-]?[0-9][0-9,]*\.?[0-9]*)%?\*\*", README)
    assert len(bold) >= 30
    missing = [b for b in bold if round(float(b.replace(",", "")), 2) not in numbers]
    assert not missing, f"README numbers not found in outputs: {missing}"


def test_readme_table_numbers_come_from_outputs():
    numbers = _output_numbers()
    missing = []
    for line in README.splitlines():
        if not line.startswith("|") or set(line) <= set("|-: "):
            continue
        for token in re.findall(r"(?<![\w.])[+-]?\d[\d,]*\.\d+|(?<![\w.])\d{1,3}(?:,\d{3})+", line):
            if round(float(token.replace(",", "")), 2) not in numbers:
                missing.append((token, line[:60]))
    assert not missing, missing


def test_readme_links_exist():
    for link in re.findall(r"\]\((?!https?://)([^)#]+)\)", README):
        assert (ROOT / link).exists(), link


def test_documents_and_bpmn():
    for doc in ["kpi_definitions.md", "brd_user_stories_uat.md", "dashboard_spec.md", "process_map_automation.md"]:
        assert (ROOT / "docs" / doc).stat().st_size > 2000, doc
    tree = ET.parse(ROOT / "docs" / "to_be_rebalancing.bpmn")
    ns = {"bpmn": "http://www.omg.org/spec/BPMN/20100524/MODEL", "bpmndi": "http://www.omg.org/spec/BPMN/20100524/DI"}
    process = tree.find("bpmn:process", ns)
    ids = {el.get("id") for el in process.iter() if el.get("id")}
    flows = process.findall("bpmn:sequenceFlow", ns)
    assert len(flows) >= 10
    for f in flows:
        assert f.get("sourceRef") in ids and f.get("targetRef") in ids
    shapes = {s.get("bpmnElement") for s in tree.iter("{%s}BPMNShape" % ns["bpmndi"])}
    nodes = [el.get("id") for el in process if not el.tag.endswith(("sequenceFlow", "laneSet", "documentation"))]
    assert set(nodes) <= shapes


def test_no_raw_data_tracked():
    gitignore = (ROOT / ".gitignore").read_text(encoding="utf-8")
    assert "data/raw/*" in gitignore and "outputs/*.duckdb" in gitignore
