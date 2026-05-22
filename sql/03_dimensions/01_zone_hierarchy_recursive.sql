-- The TLC zone lookup is naturally three-level: zone → borough → service_zone.
-- We materialize the implicit hierarchy as an explicit edge list, then walk it
-- with a recursive CTE to produce a (node, ancestor, depth, path) table that
-- can answer questions like "give me every zone under Brooklyn" in one join.

-- 1) Build the dim_zone table (one row per location).
CREATE OR REPLACE TABLE dim.zone AS
SELECT
    LocationID                                       AS zone_id,
    Zone                                             AS zone_name,
    Borough                                          AS borough,
    service_zone
FROM raw.taxi_zones_v1
WHERE LocationID IS NOT NULL;

-- 2) Explicit edge list: each non-root node points to its parent.
--    "Manhattan/Midtown Center" has parent "Manhattan" has parent "Yellow Zone".
CREATE OR REPLACE TABLE dim.zone_edges AS
WITH nodes AS (
    -- service_zone roots (depth 0)
    SELECT DISTINCT 'svc:' || service_zone AS node_id,
                    NULL::VARCHAR          AS parent_id,
                    service_zone           AS label,
                    'service_zone'         AS level
    FROM dim.zone WHERE service_zone IS NOT NULL
    UNION ALL
    -- boroughs roll up to service zones
    SELECT DISTINCT 'bor:' || z.service_zone || '/' || z.borough     AS node_id,
                    'svc:' || z.service_zone                          AS parent_id,
                    z.borough                                         AS label,
                    'borough'                                         AS level
    FROM dim.zone z WHERE z.borough IS NOT NULL
    UNION ALL
    -- zones roll up to (service_zone/borough)
    SELECT
        'zone:' || zone_id::VARCHAR                                   AS node_id,
        'bor:' || service_zone || '/' || borough                      AS parent_id,
        zone_name                                                     AS label,
        'zone'                                                        AS level
    FROM dim.zone
)
SELECT * FROM nodes;

-- 3) Recursive walk from each root to every descendant.
CREATE OR REPLACE TABLE dim.zone_hierarchy AS
WITH RECURSIVE walk AS (
    -- Anchor: root nodes have no parent
    SELECT
        node_id           AS root_id,
        node_id           AS descendant_id,
        label             AS root_label,
        label             AS descendant_label,
        level             AS descendant_level,
        0                 AS depth,
        [label]           AS path
    FROM dim.zone_edges
    WHERE parent_id IS NULL

    UNION ALL

    SELECT
        w.root_id,
        e.node_id,
        w.root_label,
        e.label,
        e.level,
        w.depth + 1,
        list_concat(w.path, [e.label])
    FROM walk w
    JOIN dim.zone_edges e ON e.parent_id = w.descendant_id
)
SELECT * FROM walk;

-- Examples of what the recursive walk enables:
-- (1) Every zone under Manhattan (descendants of any depth):
-- SELECT descendant_label
-- FROM dim.zone_hierarchy
-- WHERE root_label LIKE '%' AND path[2] = 'Manhattan' AND descendant_level = 'zone';
SELECT depth, COUNT(*) AS nodes_at_depth
FROM dim.zone_hierarchy
GROUP BY depth ORDER BY depth;
