-- Trip demand rolled up the zone hierarchy.
-- Joins staging.trips (clean only) to dim.zone_scd2 (current version) and
-- uses dim.zone_hierarchy to attach the borough and service-zone roll-up.
WITH current_zone AS (
    SELECT zone_id, zone_name, borough, service_zone
    FROM dim.zone_scd2
    WHERE is_current
),
trip_zones AS (
    SELECT
        t.trip_id,
        cz.zone_name,
        cz.borough,
        cz.service_zone
    FROM staging.trips t
    JOIN current_zone cz ON cz.zone_id = t.pu_location_id
    WHERE t.is_clean
)
SELECT
    service_zone,
    borough,
    COUNT(*)                                              AS pickup_trips,
    ROUND(100.0 * COUNT(*)
                 / SUM(COUNT(*)) OVER (PARTITION BY service_zone), 2)
                                                          AS pct_within_service_zone,
    RANK() OVER (PARTITION BY service_zone ORDER BY COUNT(*) DESC)
                                                          AS rank_within_service_zone
FROM trip_zones
GROUP BY service_zone, borough
ORDER BY service_zone, pickup_trips DESC;
