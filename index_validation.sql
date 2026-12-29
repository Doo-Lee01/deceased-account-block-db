-- MySQL 8.0.46: existing indexes, representative access paths.
-- Run after schema.sql and seed_data.sql, in an isolated demo DB.
-- SELECT / EXPLAIN / SHOW only; EXPLAIN ANALYZE actually runs the SELECT.
-- The seed is small; optimizer may choose a table scan. Do not infer speedup.
SET NAMES utf8mb4;

SELECT VERSION() AS mysql_version;
SELECT table_schema, COUNT(*) AS table_count
FROM information_schema.tables
WHERE table_schema IN ('comm_code','ext_link','core_bank','channel','info_mart')
  AND table_type = 'BASE TABLE'
GROUP BY table_schema ORDER BY table_schema;

SELECT table_schema, constraint_type, COUNT(*) AS constraint_count
FROM information_schema.table_constraints
WHERE table_schema IN ('comm_code','ext_link','core_bank','channel','info_mart')
GROUP BY table_schema, constraint_type ORDER BY table_schema, constraint_type;

-- Physical indexes (including PK, UNIQUE and implicitly created FK indexes).
SELECT table_schema, table_name, index_name, non_unique,
       GROUP_CONCAT(column_name ORDER BY seq_in_index) AS indexed_columns
FROM information_schema.statistics
WHERE table_schema IN ('comm_code','ext_link','core_bank','channel','info_mart')
GROUP BY table_schema, table_name, index_name, non_unique
ORDER BY table_schema, table_name, index_name;

-- P1: account + time range; ix_txn_acct_dtm.
SELECT 'P1 account ledger range' AS scenario;
EXPLAIN SELECT txn_id, txn_dtm, txn_amt
FROM core_bank.acct_txn
WHERE acct_no='10200000000002'
  AND txn_dtm >= '2026-09-13' AND txn_dtm < '2026-09-16'
ORDER BY txn_dtm;
EXPLAIN ANALYZE SELECT txn_id, txn_dtm, txn_amt
FROM core_bank.acct_txn
WHERE acct_no='10200000000002'
  AND txn_dtm >= '2026-09-13' AND txn_dtm < '2026-09-16'
ORDER BY txn_dtm;
-- Comparison: remove this candidate from the optimizer, not from the DDL.
-- Other indexes remain eligible; this is not an unindexed-table benchmark.
EXPLAIN ANALYZE SELECT txn_id, txn_dtm, txn_amt
FROM core_bank.acct_txn IGNORE INDEX (ix_txn_acct_dtm)
WHERE acct_no='10200000000002'
  AND txn_dtm >= '2026-09-13' AND txn_dtm < '2026-09-16'
ORDER BY txn_dtm;

-- P2: active block / start time; ix_block_status or ix_block_start.
SELECT 'P2 active block' AS scenario;
EXPLAIN SELECT cust_no, block_start_dtm
FROM core_bank.death_block
WHERE block_status_cd = '20'
  AND block_start_dtm <= '2026-09-15 15:00:00';

-- P3: as-of history; ix_chist_current and uk_cust_hist_current are candidates.
SELECT 'P3 historical customer state' AS scenario;
EXPLAIN SELECT after_status_cd, valid_from_dtm, valid_to_dtm
FROM core_bank.cust_status_hist
WHERE cust_no = 'C0000000005'
  AND valid_from_dtm <= '2026-09-15 15:00:00'
  AND valid_to_dtm > '2026-09-15 15:00:00';

-- P4: exception request queue; ix_exreq_status.
SELECT 'P4 exception request queue' AS scenario;
EXPLAIN SELECT exc_request_id, request_dtm, request_amt
FROM core_bank.exc_request
WHERE exc_status_cd = 'REJ'
  AND request_dtm >= '2026-09-14' AND request_dtm < '2026-09-16'
ORDER BY request_dtm;

-- P5: target + period audit search; ix_audit_target.
SELECT 'P5 audit access history' AS scenario;
EXPLAIN SELECT access_log_id, access_dtm, purpose_cd
FROM info_mart.audit_death_access
WHERE target_cust_no = 'C0000000002'
  AND access_dtm >= '2026-09-13' AND access_dtm < '2026-09-16'
ORDER BY access_dtm;

-- P6: effective rule lookup as used by JdbcBlockRuleRepository.
SELECT 'P6 policy lookup' AS scenario;
EXPLAIN SELECT rule_id, allow_yn, exception_possible_yn, reject_rsp_cd
FROM core_bank.block_rule
WHERE txn_type_cd='WDR' AND dr_cr_cd='O'
  AND '2026-09-13' BETWEEN apply_from_dt AND apply_to_dt;
