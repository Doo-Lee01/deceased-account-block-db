# 인덱스 설계 의도와 실행계획 확인

[README](../README.md) · [DDL](../schema.sql) · [검증 SQL](../index_validation.sql)

## 1. 인덱스와 대상 질의

16개는 schema.sql의 명시적 CREATE INDEX 문 개수이다. PK·UNIQUE 및 InnoDB의 FK 지원 인덱스를 합한 실제 물리 인덱스 개수와 다르다.

| 인덱스 | 컬럼 순서 | 설계 의도 |
| --- | --- | --- |
| ix_txn_acct_dtm | acct_no, txn_dtm | 특정 계좌의 기간별 원장과 시간순 조회 |
| ix_txn_dtm | txn_dtm | 계좌를 지정하지 않는 시간 범위 조회 |
| ix_block_start | block_start_dtm | 차단 효력 시작 시점 조회 |
| ix_block_status | block_status_cd | 차단 중인 고객 필터 |
| ix_chist_current | cust_no, valid_from_dtm | 고객의 시점별 상태 |
| ix_ahist_current | acct_no, valid_from_dtm | 계좌의 시점별 상태 |
| ix_exreq_status | exc_status_cd, request_dtm | 상태별 예외인출 업무 목록 |
| ix_atres_dt | process_dt | 자동이체 처리일별 조회 |
| ix_erec_hash | rrn_hash | 수신 레코드 매칭 후보 검색 |
| ix_erec_match | match_status_cd | 미매칭·다건매칭 업무 대상 필터 |
| ix_erec_report | death_report_dt | 신고일자별 레코드 조회 |
| ix_einq_target | target_cust_no, request_dtm | 고객별 대외 조회 이력 |
| ix_creq_acct | acct_no, request_dtm | 계좌별 채널 요청 추적 |
| ix_cdec_dtm | decision_dtm | 판정 시각 기준 조회 |
| ix_audit_target | target_cust_no, access_dtm | 고객별 감사 이력 |
| ix_audit_purpose | purpose_cd, access_dtm | 목적별 감사 이력 |

복합 인덱스는 등치 조건을 선두에 두고 시간 범위를 뒤에 둔 형태가 많다. 선두 컬럼 없이 시간만 조회하는 질의에는 별도 시간 인덱스가 필요할 수 있다. 상태 코드처럼 선택도가 낮은 컬럼은 데이터 분포에 따라 전체 스캔이 더 효율적일 수 있다.

## 2. 재현 순서

운영 DB가 아닌 별도 학습용 MySQL에서만 실행한다. schema.sql은 기존 5개 스키마를 DROP하므로 실제 데이터가 있는 DB에 실행하면 안 된다.

~~~sh
mysql -u root -p --default-character-set=utf8mb4 < schema.sql
mysql -u root -p --default-character-set=utf8mb4 < seed_data.sql
mysql -u root -p --default-character-set=utf8mb4 < index_validation.sql
~~~

스크립트는 조회만 한다. EXPLAIN ANALYZE는 SELECT를 실제 수행한다. 제약조건 위반 테스트는 별도 데이터(정상 INSERT 포함)를 남기므로 이 실행계획 검증 전에는 실행하지 않는 것이 좋다.

| 검증 | 후보 인덱스 | 확인할 내용 |
| --- | --- | --- |
| P1 원장 계좌·기간 | ix_txn_acct_dtm | 사용 키·범위 접근·정렬 여부, IGNORE INDEX 비교 |
| P2 유효 차단 | ix_block_status / ix_block_start | 선택도에 따른 후보 선택 |
| P3 고객의 시점별 이력 | ix_chist_current / uk_cust_hist_current | 구간 시작·종료 필터 |
| P4 예외인출 처리 목록 | ix_exreq_status | 상태와 신청기간의 복합 조건 |
| P5 고객 감사 이력 | ix_audit_target | 고객별 시간 범위 검색 |
| P6 유효 정책 조회 | uk_rule_current | 유형·방향 prefix 및 종료일 범위 |

## 3. 결과 해석 기준

- EXPLAIN의 type, possible_keys, key, rows, filtered, Extra를 함께 기록한다. 후보가 있다고 실제로 선택된 것은 아니다.
- EXPLAIN ANALYZE에서는 actual time, rows, loops, 스캔·정렬 노드를 기록한다.
- P1의 IGNORE INDEX는 해당 인덱스만 후보에서 제외한다. FK/UNIQUE 등 다른 인덱스는 여전히 사용 가능하다.
- 기존 seed는 약 100행 전체에 분산되고 원장 자체는 10행이므로 성능 개선 비율을 일반화할 수 없다. 실제 비교를 하려면 별도 합성 대량 데이터, 동일 조건과 반복 실행, 행 수 및 인덱스 저장/쓰기 비용을 함께 기록한다.
- 실행 결과 없이 인덱스 적용이나 성능 향상을 확정하지 않는다.

**현재 상태:** 정적 DDL/쿼리 검토 완료. 신규 EXPLAIN 실행 결과는 아직 수집하지 않았다. 기존 README의 MySQL 검증 기록은 업무 조회와 제약 테스트에 대한 기록이며, 이 스크립트의 실행 증거는 아니다.
