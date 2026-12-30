# Business requirements, user stories and UAT

Status: proposed design for a portfolio case study. The operator's actual processes, fleet size, crew capacity and service levels are not published in the trip data; everything below is a proposal built on the analysis.

## Business requirements

**Objective:** give the Jersey City and Hoboken rebalancing team a daily, data-driven worklist that prepares stations for the weekday morning peak, and a reporting pack that measures whether it works.

**Scope:** station-level demand analytics, pre-peak worklist generation, crew task tracking, undocked-bike follow-up, monthly KPI reporting and a rider-incentive pilot.

**Out of scope:** vehicle routing optimisation, pricing changes, station siting and New York City stations.

| Stakeholder | Interest |
|---|---|
| Operations Manager | Service reliability, crew cost and KPI reporting |
| Rebalancing Lead (dispatcher) | A clear, ordered task list each morning |
| Field Crew | Simple tasks on a phone: where, what, how many |
| Fleet Manager | Undocked and lost bikes, e-bike battery workload |
| Customer Service | Complaints about empty or full stations |
| Data / BI Analyst | Reliable data pipeline and dashboard |
| Municipal partner | Transparent public service reporting |

| ID | Requirement | Priority |
|---|---|---|
| BR01 | Load each monthly trip file, verify checksum, schema and row count, and stop on any critical data-quality failure. | Must |
| BR02 | Remove duplicate rides published in two monthly files, keeping one copy, and log the count. | Must |
| BR03 | Correct trip durations affected by daylight-saving changes and flag trips that cannot be corrected. | Must |
| BR04 | Calculate departures, arrivals and net flow for each station-day and for the weekday 07:00-09:59 window. | Must |
| BR05 | Rank stations by average weekday-AM \|net flow\| over the most recent 13 weeks and publish the top 15 with direction and quantity. | Must |
| BR06 | Compare each station's AM net flow with its dock capacity and flag stations where it exceeds capacity. | Must |
| BR07 | Create crew tasks before 05:30 on weekdays and record completion, quantity moved and time. | Must |
| BR08 | Create a recovery case for any trip with no end station that is still open after 24 hours. | Should |
| BR09 | Report monthly KPIs: trips per day, imbalance ratio (day and AM peak), bike deficit, undocked trips per 1,000. | Must |
| BR10 | Support a randomised pilot by assigning incentive and control weeks per station and keeping the assignment. | Should |
| BR11 | Allow the Rebalancing Lead to override or skip a task, with a reason. | Must |

**Non-functional requirements:** no rider-identifying data is used or stored; the worklist job is idempotent (a rerun does not duplicate tasks); the pipeline completes before 05:00; data and logic are versioned so any KPI can be reproduced.

**Risks:** priorities drift with the seasons; capacity snapshots go out of date; arrivals from New York City are missing; crews may be unable to reach Hoboken waterfront stations quickly. Mitigations: rolling 13-week ranking, monthly capacity refresh, a cross-river adjustment once New York files are added, and manual override.

## User stories and acceptance criteria

| ID | User story | Acceptance criteria | Requirements |
|---|---|---|---|
| US01 | As a Rebalancing Lead, I want a ranked list of stations to prepare before 07:00 so that crews work where the morning peak creates the most imbalance. | The list contains 15 stations ordered by average weekday-AM \|net flow\|; each row shows direction, quantity and capacity. | BR04, BR05, BR06 |
| US02 | As a Field Crew member, I want each task to state "stock N bikes" or "free N docks" so that I know what to do on arrival. | The quantity is the rounded-up average AM net flow; when it exceeds capacity, the task says to fill or empty the station and schedules a mid-peak visit. | BR05, BR06, BR07 |
| US03 | As an Operations Manager, I want the imbalance ratio for the whole day and for the AM peak so that I can see where workload really comes from. | Both ratios are shown by month and reconcile to station-day totals. | BR04, BR09 |
| US04 | As a Data Analyst, I want the load to stop on corrupt or duplicated data so that the worklist is never built from bad inputs. | A checksum mismatch, conflicting duplicate copies or negative durations after correction stop the pipeline with a logged reason. | BR01, BR02, BR03 |
| US05 | As a Fleet Manager, I want a case for each bike not docked within 24 hours so that recovery starts quickly. | One case per ride; no duplicates on rerun; the case closes when the bike is docked. | BR08 |
| US06 | As an Operations Manager, I want to test a rider incentive with randomised weeks so that I can judge its effect before scaling it. | Each pilot station has a recorded assignment for every pilot week; results compare incentive and control weeks for the same station. | BR10 |
| US07 | As a Rebalancing Lead, I want to override a task with a reason so that I can respond to road closures and events. | Overrides require a reason code and are visible on the dashboard. | BR11 |

## UAT test cases

| ID | Story | Data | Steps | Expected result |
|---|---|---|---|---|
| UAT01 | US04 | Published files | Run `download_data.py` and `run_pipeline.py`. | 987,285 source rows verified; 18 duplicate copies removed; 987,265 analysis trips. |
| UAT02 | US04 | Test fixture | Change one byte in a monthly CSV and rerun. | Download script reports a checksum mismatch; the pipeline does not run. |
| UAT03 | US04 | Published files | Inspect `dq_checks.csv`. | All critical checks are 0; 18 fall-back negative durations corrected; 6 spring-forward spans corrected. |
| UAT04 | US03 | Published files | Sum station-day departures for a date and compare with trips that started that day at a known station. | Totals match; the 3 trips with no start station are excluded from station flows only. |
| UAT05 | US01 | Published files | Open `proposed_rebalancing_worklist.csv`. | 15 rows, ordered by average weekday-AM \|net flow\|, first station Grove St PATH. |
| UAT06 | US02 | Published files | Check stations where AM pressure ratio is above 1. | Action reads "Empty by 07:00 and add a mid-peak collection or dock valet". |
| UAT07 | US03 | Published files | Compare `kpi_am_peak_monthly` and `kpi_rebalancing_monthly` for one month. | AM-peak imbalance ratio is several times the whole-day ratio. |
| UAT08 | US05 | Test fixture | Insert a ride with no end station 25 hours old; run the flow twice. | Exactly one recovery case is created. |
| UAT09 | US06 | Test fixture | Generate pilot assignments for 15 stations and 8 weeks; rerun. | Assignments are unchanged on rerun; each station has incentive and control weeks. |
| UAT10 | US07 | Test fixture | Override a task with no reason, then with a reason. | Without a reason the override is rejected; with a reason it is saved and shown. |
| UAT11 | US01 | Test fixture | Run the worklist job twice for the same date. | No duplicate tasks are created. |
| UAT12 | US03 | Published files | Check 23 Feb 2026 in the daily KPIs. | The day is present with zero trips and flagged; per-day averages include it. |

## Traceability

| Requirement | Stories | UAT |
|---|---|---|
| BR01 | US04 | UAT01, UAT02 |
| BR02 | US04 | UAT01 |
| BR03 | US04 | UAT03 |
| BR04 | US01, US03 | UAT04, UAT07, UAT12 |
| BR05 | US01, US02 | UAT05, UAT11 |
| BR06 | US01, US02 | UAT06 |
| BR07 | US02 | UAT11 |
| BR08 | US05 | UAT08 |
| BR09 | US03 | UAT07, UAT12 |
| BR10 | US06 | UAT09 |
| BR11 | US07 | UAT10 |
