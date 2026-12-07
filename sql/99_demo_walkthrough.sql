-- =============================================================================
-- 99_demo_walkthrough.sql  -  SkyPoints live demo script (READ-ONLY)
--
-- How to use:
--   Snowsight -> Projects -> Worksheets -> + SQL Worksheet -> paste this file.
--   Run ONE block at a time (put the cursor inside it, press Ctrl+Enter).
--   Nothing here changes data. Every query is a SELECT / SHOW / LIST.
--
-- Story order:
--   0. Context      1. Architecture     2. Config (rules as data)
--   3. Files/Stage  4. RAW (lossless)   5. STAGING (parse, Age, Stale)
--   6. Data quality 7. Latest record wins
--   8. Country move + country tables    9. JSON redemptions (VARIANT/FLATTEN)
--  10. Member <-> redemption join      11. Reconciliation + proof
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 0. CONTEXT
-- Say: "Role, warehouse and database for the demo. The warehouse is XSMALL
--       with AUTO_SUSPEND 60 seconds, so it only costs credits while running."
-- -----------------------------------------------------------------------------
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE SKYPOINTS_ETL_WH;
USE DATABASE SKYPOINTS;

SHOW WAREHOUSES LIKE 'SKYPOINTS_ETL_WH';


-- -----------------------------------------------------------------------------
-- 1. ARCHITECTURE: five schemas, one job each
-- Say: "RAW = what arrived. STAGING = cleaned and checked. CORE = trusted.
--       AUDIT = why something happened. CONFIG = business rules stored as data.
--       All of it was created from version-controlled SQL with
--       'make snowflake-deploy', not by clicking in the UI."
-- -----------------------------------------------------------------------------
SHOW SCHEMAS IN DATABASE SKYPOINTS;

SELECT table_schema, table_name, table_type, row_count
FROM SKYPOINTS.INFORMATION_SCHEMA.TABLES
WHERE table_schema IN ('RAW', 'STAGING', 'CORE', 'AUDIT', 'CONFIG')
ORDER BY table_schema, table_name;


-- -----------------------------------------------------------------------------
-- 2. CONFIG: rules are data, not hard-coded logic
-- Say: "Source countries arrive as AU, PHIL, USA... I normalise to ISO alpha-3
--       and route by config. Adding a country = adding a row, not rewriting SQL.
--       These were inserted with MERGE, so redeploying never duplicates them."
-- -----------------------------------------------------------------------------
SELECT * FROM CONFIG.COUNTRY_ALIAS   ORDER BY iso3_code, source_code;   -- 11 rows
SELECT * FROM CONFIG.COUNTRY_ROUTING ORDER BY iso3_code;                -- 5 rows
SELECT * FROM CONFIG.TIER            ORDER BY tier_code;                -- 3 rows


-- -----------------------------------------------------------------------------
-- 3. FILES IN THE STAGE
-- Say: "Stage = WHERE the files are. File format = HOW to read them.
--       COPY INTO = load them. For the demo I used an internal stage; in
--       production this is Azure Blob Storage behind an external stage."
-- -----------------------------------------------------------------------------
LIST @RAW.STG_SKYPOINTS_INBOUND;      -- 2 member files + 2 redemption files

SHOW FILE FORMATS IN SCHEMA RAW;      -- FF_MEMBER_LINE (whole line), FF_REDEMPTION_JSON


-- -----------------------------------------------------------------------------
-- 4. RAW: lossless landing, one physical line = one row
-- Say: "I don't split columns while loading. The two files have DIFFERENT
--       headers: Day 1 has no Post_Code. Positional loading would silently put
--       DOB into Post_Code. So RAW keeps the exact line plus lineage
--       (file name + row number), and parsing happens later by header name."
-- -----------------------------------------------------------------------------
SELECT source_file, file_row_number, raw_line
FROM RAW.MEMBER_LANDING
ORDER BY source_file, file_row_number;            -- 14 rows = 2 headers + 12 details

-- The key finding: compare the two headers
SELECT source_file, raw_line AS header_line,
       CONTAINS(raw_line, 'Post_Code') AS has_post_code
FROM RAW.MEMBER_LANDING
WHERE raw_line LIKE '|H|%';

-- JSON is stored as VARIANT (Snowflake's semi-structured type)
SELECT source_file, file_row_number, payload
FROM RAW.REDEMPTION_LANDING
ORDER BY source_file, file_row_number;            -- 4 parent JSON objects


-- -----------------------------------------------------------------------------
-- 5. STAGING: parsed, typed, Age + Stale_Member derived
-- Say: "Age and Stale are calculated as of the FILE's business date, not today,
--       so re-running an old file gives the same answer. Stale = more than 90
--       days since last flight (exactly 90 is not stale)."
-- -----------------------------------------------------------------------------
SELECT source_file, file_row_number, member_id, member_name,
       dob_raw, dob, business_date, age,
       last_flight_date, days_since_last_flight, is_stale_member,
       country_raw, country_code, post_code_raw
FROM STAGING.MEMBER_STG
ORDER BY source_file, file_row_number;            -- 12 rows

-- Proof that header-driven parsing worked:
-- Day-1 Elena: Post_Code NULL, DOB correct. Day-2 Ravi: Post_Code 10001.
SELECT source_file, member_name, post_code_raw, dob_raw, dob
FROM STAGING.MEMBER_STG
WHERE member_name IN ('Elena', 'Ravi')
ORDER BY source_file, file_row_number;

-- TRY_TO_DATE returns NULL instead of failing -> we keep the raw value and log it
SELECT TRY_TO_DATE('20231345', 'YYYYMMDD') AS month_13_becomes_null,
       TRY_TO_DATE('03051985', 'MMDDYYYY') AS dob_parses_ok;

-- Country normalisation: PHIL -> PHL, AU -> AUS
SELECT member_name, country_raw, country_code
FROM STAGING.MEMBER_STG
WHERE country_raw <> country_code OR country_code IS NULL;


-- -----------------------------------------------------------------------------
-- 6. DATA QUALITY: ERROR blocks a record, WARNING only logs it
-- Say: "Bad data never disappears silently and never reaches CORE.
--       ERROR = rejected (Liam: no ID, Omar: month 13 + UAE, Sara: short row).
--       WARNING = loaded but logged (tier XYZ, short IDs 22345/2256)."
-- -----------------------------------------------------------------------------
SELECT severity, rule_code, COUNT(*) AS issues
FROM AUDIT.DQ_ISSUES
GROUP BY severity, rule_code
ORDER BY severity, rule_code;

SELECT severity, rule_code, member_id, txn_id, column_name, message
FROM AUDIT.DQ_ISSUES
WHERE feed = 'MEMBERS'
ORDER BY severity, rule_code;

-- The three rejected members stay traceable in STAGING
SELECT member_name, member_id, source_file, file_row_number, dq_status
FROM STAGING.MEMBER_STG
WHERE dq_status = 'REJECTED';


-- -----------------------------------------------------------------------------
-- 7. LATEST RECORD WINS
-- Say: "There is no change timestamp, so 'latest' = file business date, then
--       extract time, then row number. ROW_NUMBER ranks each member's versions,
--       QUALIFY keeps rank 1. Flight date is NOT used: a member can move
--       country without flying."
-- -----------------------------------------------------------------------------
-- See the ranking itself (rank 1 = winner)
SELECT member_id, member_name, country_code, tier_code,
       business_date, file_row_number, dq_status,
       ROW_NUMBER() OVER (
           PARTITION BY member_id                       -- one group per member
           ORDER BY business_date DESC,                 -- newest file first
                    extract_ts DESC,                    -- later extract first
                    file_row_number DESC                -- later line first
       ) AS recency_rank
FROM STAGING.MEMBER_STG
WHERE member_id IN ('223458', '223460')                 -- Ravi and Priya
ORDER BY member_id, recency_rank;

-- Result in CORE: Priya = GLD from row 4 (not SLV from row 3)
SELECT member_id, member_name, tier_code, last_flight_date, file_row_number
FROM CORE.MEMBER_CURRENT
WHERE member_id = '223460';


-- -----------------------------------------------------------------------------
-- 8. COUNTRY MOVE + COUNTRY TABLES
-- Say: "MEMBER_CURRENT is the single source of truth: one row per member.
--       Country tables are published FROM it, so Ravi can never be in both
--       India and USA. The move is recorded in AUDIT."
-- -----------------------------------------------------------------------------
SELECT member_id, member_name, country_code, tier_code, age, is_stale_member, business_date
FROM CORE.MEMBER_CURRENT
ORDER BY member_id;                                     -- 7 members

SELECT * FROM AUDIT.MEMBER_COUNTRY_MOVES;              -- 223458  IND -> USA

SELECT 'INDIA' AS tbl, COUNT(*) AS ravi_rows FROM CORE.TABLE_INDIA WHERE member_id = '223458'
UNION ALL
SELECT 'USA',          COUNT(*)              FROM CORE.TABLE_USA   WHERE member_id = '223458';
-- INDIA 0, USA 1

SELECT 'USA' AS country, COUNT(*) AS members FROM CORE.TABLE_USA
UNION ALL SELECT 'IND', COUNT(*) FROM CORE.TABLE_INDIA
UNION ALL SELECT 'PHL', COUNT(*) FROM CORE.TABLE_PHILIPPINES
UNION ALL SELECT 'CAN', COUNT(*) FROM CORE.TABLE_CANADA
UNION ALL SELECT 'AUS', COUNT(*) FROM CORE.TABLE_AUSTRALIA;   -- 3,1,1,1,1 = 7

-- "Age as of today" without rewriting history: the live view
SELECT member_id, member_name, age AS age_today, is_stale_member AS stale_today
FROM CORE.V_MEMBER_CURRENT_LIVE
ORDER BY member_id;


-- -----------------------------------------------------------------------------
-- 9. JSON REDEMPTIONS: VARIANT + LATERAL FLATTEN
-- Say: "One JSON object holds a LIST of transactions. LATERAL FLATTEN turns
--       each list element into its own row. I validate per transaction (txn_id):
--       RX20002 (-50 miles) is rejected, its sibling RX20001 stays valid.
--       That was a real bug I found and fixed."
-- -----------------------------------------------------------------------------
-- Live flatten straight from RAW
SELECT r.source_file,
       r.payload:member_id::VARCHAR      AS member_id,
       r.payload:feed_date::VARCHAR      AS feed_date,
       f.index                           AS position_in_list,
       f.value:txn_id::VARCHAR           AS txn_id,
       f.value:miles_redeemed::NUMBER    AS miles,
       f.value:status::VARCHAR           AS status
FROM RAW.REDEMPTION_LANDING r,
     LATERAL FLATTEN(INPUT => r.payload:redemptions) f
ORDER BY r.source_file, r.file_row_number, f.index;     -- 6 transaction versions

-- Staging status per transaction
SELECT txn_id, member_id, miles_redeemed, status, feed_date, dq_status
FROM STAGING.REDEMPTION_TXN_STG
ORDER BY source_file, file_row_number, txn_index;

-- Final state: 4 transactions, RX10092 = COMPLETED (PENDING on day 1), no RX20002
SELECT txn_id, member_id, miles_redeemed, status, feed_date
FROM CORE.REDEMPTION_TXN
ORDER BY txn_id;

SELECT severity, rule_code, member_id, txn_id, message
FROM AUDIT.DQ_ISSUES
WHERE feed = 'REDEMPTIONS';                              -- INVALID_MILES, ORPHAN_REDEMPTION


-- -----------------------------------------------------------------------------
-- 10. JOIN REDEMPTIONS TO MEMBERS (Deliverable 4)
-- Say: "Join on member_id as text (never cast: leading zeros). Aggregate to
--       member grain FIRST so member rows are not duplicated (no fan-out).
--       LEFT JOIN keeps members without redemptions. 999999 is an orphan."
-- -----------------------------------------------------------------------------
WITH txn AS (
    SELECT member_id,
           SUM(IFF(status = 'COMPLETED', miles_redeemed, 0)) AS completed_miles,
           COUNT(*)                                          AS txn_count
    FROM CORE.REDEMPTION_TXN
    GROUP BY member_id
)
SELECT m.member_id, m.member_name, m.country_code,
       COALESCE(t.completed_miles, 0) AS completed_miles,
       COALESCE(t.txn_count, 0)       AS txn_count
FROM CORE.MEMBER_CURRENT m
LEFT JOIN txn t ON t.member_id = m.member_id
ORDER BY m.member_id;

-- Orphans: redemptions with no member profile
SELECT r.*
FROM CORE.REDEMPTION_TXN r
LEFT JOIN CORE.MEMBER_CURRENT m ON m.member_id = r.member_id
WHERE m.member_id IS NULL;                               -- RX30001 / 999999


-- -----------------------------------------------------------------------------
-- 11. RECONCILIATION + PROOF
-- Say: "Every input row is accounted for exactly once: 12 = 7 + 3 + 2.
--       I also re-ran everything: second COPY loaded 0 files, second MERGE
--       changed 0 rows -> idempotent. 13 assertions pass ('make snowflake-assert')."
-- -----------------------------------------------------------------------------
SELECT dq_status, COUNT(*) AS rows_
FROM STAGING.MEMBER_STG
GROUP BY dq_status
ORDER BY dq_status;                                      -- PUBLISHED 7, REJECTED 3, SUPERSEDED 2

SELECT
    (SELECT COUNT(*) FROM RAW.MEMBER_LANDING)      AS raw_lines,          -- 14
    (SELECT COUNT(*) FROM STAGING.MEMBER_STG)      AS staged_rows,        -- 12
    (SELECT COUNT(*) FROM CORE.MEMBER_CURRENT)     AS current_members,    -- 7
    (SELECT COUNT(*) FROM CORE.REDEMPTION_TXN)     AS current_redemptions,-- 4
    (SELECT COUNT(*) FROM AUDIT.DQ_ISSUES)         AS dq_issues;          -- 15

-- Streams: the change-data-capture foundation for production (Tasks would consume them)
SHOW STREAMS IN SCHEMA RAW;
