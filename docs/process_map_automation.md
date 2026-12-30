# Rebalancing process map and Power Automate specification

The current-state process is an assumed baseline: the trip data does not describe how the operator actually dispatches crews. The future state is a proposal and has not been deployed.

## As-is (assumed)

```mermaid
flowchart LR
    subgraph D[Dispatcher]
      A([Shift start]) --> B[Check live station map]
      B --> C[Pick stations that look empty or full]
      C --> E[Phone or message crews]
    end
    subgraph F[Field Crew]
      E --> G[Drive to station]
      G --> H[Load or unload bikes]
      H --> I[Report by message]
    end
    subgraph R[Customer Service]
      J[Rider complaint: no bike / no dock] --> B
    end
    I --> K([End])
```

Assumed pain points to validate: the morning peak is handled reactively after stations are already empty or full; busy stations are prioritised over imbalanced ones; task completion is not recorded, so the effect cannot be measured.

## To-be process

An editable BPMN 2.0 model with diagram layout is in [to_be_rebalancing.bpmn](to_be_rebalancing.bpmn) (opens in bpmn.io or Camunda Modeler).

```mermaid
flowchart LR
    subgraph S[Data platform]
      A([Daily 04:30 schedule]) --> B[Load trip files and run DQ checks]
      B --> C{Critical checks pass?}
      C -- No --> X[Alert BI Analyst; keep yesterday's worklist]
      C -- Yes --> D[Rank stations by 13-week weekday AM net flow]
      D --> E[Join capacity; compute AM pressure ratio]
    end
    subgraph L[Rebalancing Lead]
      E --> F[Review worklist; override with reason]
    end
    subgraph P[Power Automate]
      F --> G[Create crew tasks before 05:30]
      G --> H{AM pressure ratio > 1?}
      H -- Yes --> I[Add mid-peak visit or dock valet task]
      H -- No --> J[Single pre-peak task]
    end
    subgraph C2[Field Crew]
      I --> K[Complete task in app: quantity, time]
      J --> K
    end
    K --> M[Log to task table; refresh dashboard]
    M --> N([End])
```

## Power Automate flows

### Flow 1: Daily worklist (scheduled, weekdays 05:00)

| Step | Action | Detail |
|---|---|---|
| 1 | Recurrence | Monday-Friday 05:00 America/New_York |
| 2 | Get file content | `proposed_rebalancing_worklist.csv` and `pipeline_summary.json` from SharePoint/OneDrive |
| 3 | Condition | If the pipeline run date is not today, post to the Teams channel "Rebalancing" and stop (fail closed). |
| 4 | Apply to each row | Check whether a task already exists in the Planner/Dataverse table for station_id + date (idempotency); skip if so. |
| 5 | Create item | Task: station, action text, quantity, due 07:00; for AM pressure ratio above 1, create a second task due 08:15. |
| 6 | Post adaptive card | Teams card to the Rebalancing Lead with Approve / Override (reason required) buttons. |
| 7 | Log run | Row count, overrides and run time written to the audit table. |

### Flow 2: Undocked bike recovery (scheduled, hourly)

| Step | Action | Detail |
|---|---|---|
| 1 | Recurrence | Every hour |
| 2 | List rows | Rides with no end station, started more than 24 hours ago, with no open case |
| 3 | Create case | One recovery case per ride_id; assign to Fleet Manager queue |
| 4 | Close case | When the bike is docked, close automatically and record time to recovery |

### Flow 3: Pilot assignment (manual trigger, once per pilot)

Generates a reproducible random week assignment for each pilot station (seeded), writes it to a locked table and emails the assignment summary to the Operations Manager. Reruns return the stored assignment.

## Controls

- Fail closed: no new tasks if the data is stale or a critical check fails.
- Every override needs a reason code; overrides are reviewed weekly.
- The ranking and thresholds are versioned; the version is stored on each task.
