-- Point-in-time ("as of") analysis: which version of each zone was valid
-- for each trip, given the pickup timestamp? This is the payoff of SCD2 —
-- it lets historical reports stay consistent even after dimensions change.
--
-- Parameters:
--   $as_of_date           DATE — pick any date to see the zone state then.
WITH zone_as_of AS (
    SELECT zone_id, zone_name, borough, service_zone, valid_from, valid_to
    FROM dim.zone_scd2
    WHERE valid_from <= $as_of_date::DATE
      AND ($as_of_date::DATE < valid_to OR valid_to IS NULL)
),
trip_with_zone AS (
    SELECT
        t.trip_id,
        t.pickup_ts,
        z.zone_name,
        z.borough,
        z.service_zone
    FROM staging.trips t
    LEFT JOIN zone_as_of z ON z.zone_id = t.pu_location_id
    WHERE t.is_clean
)
SELECT
    borough,
    COUNT(*)                                        AS trips,
    COUNT(DISTINCT zone_name)                       AS distinct_zones
FROM trip_with_zone
WHERE borough IS NOT NULL
GROUP BY borough
ORDER BY trips DESC;
