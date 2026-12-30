# Data attribution

**Citi Bike System Data**, Jersey City trip histories, files JC-202512 to JC-202611. Published by Lyft Bikes and Scooters, LLC, operator of Citi Bike. https://citibikenyc.com/system-data

- Download bucket: https://s3.amazonaws.com/tripdata/index.html
- Licence: NYCBS Data Use Policy, https://citibikenyc.com/data-sharing-policy
- Station capacity: public GBFS `station_information` feed, https://gbfs.lyft.com/gbfs/2.3/bkn/en/station_information.json, snapshot taken 30 December 2026 (`snapshot_utc` column in [station_capacity_snapshot.csv](station_capacity_snapshot.csv)).

The raw trip files are not redistributed in this repository; `scripts/download_data.py` fetches them from the publisher. Derived tables and charts are included as part of this analysis. This project is an independent portfolio analysis and is not affiliated with, approved or endorsed by Lyft or Citi Bike. Rider-level data is not linked to any other information.

The publisher removes staff servicing trips, trips to or from test stations, and trips under 60 seconds before release.

No synthetic data is included in the analysis.
