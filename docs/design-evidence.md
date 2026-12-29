# 금융 업무 요구사항에서 DB 설계까지

[README](../README.md) · [도메인별 ERD](domain-erd.md) · [인덱스 검증](index-validation.md)

은행 1개사의 예금 계좌를 대상으로 한 2인 팀 학습 프로젝트이다. 아래 사례는 현재 DDL, 샘플 데이터 및 Java 소스를 연결한 것이며 실제 은행 운영 실적이 아니다. 기존 검증 기록과 이번 문서에서 새로 제안한 검증을 구분한다.

## 1. 요구사항 추적표

| 업무 요구사항 / 위험 | 테이블과 설계 장치 | 검증 근거 |
| --- | --- | --- |
| 수신 파일의 중복·레코드 추적 | ext_death_file의 uk_efile_bizdt, ext_death_record의 uk_erec_seq와 fk_erec_file | S8 매칭 분포 |
| 신고일 다음 날부터 차단 | death_block.ck_block_start, uk_block_cust | S1·S2, 제약 테스트 3·4 |
| 차단 중 입금 허용·출금 제한 | block_rule(거래유형, 방향, 유효기간), ck_rule_rsp_req | S3·S4, 테스트 8 |
| 자동이체 실패 사유 기록 | auto_transfer_result, uk_atres(약정, 처리일) | S5 |
| 예외인출 증빙·승인·지급 분리 | exc_document, exc_approval, exc_payout, fk_expay_payee, uk_expay_req | S6·S7, 테스트 9~11 |
| 잔액과 거래원장의 일치 | acct.balance_amt, acct_txn, 한 트랜잭션 내 갱신·기표 | S9, 동시성 실습 |
| 오매칭 해제와 과거 상태 조회 | death_block_hist, cust_status_hist, acct_status_hist | S8·S10·S11 |
| 처리 결과 및 감사 추적 | chnl_request / decision / response, audit_death_access | S2·S12 |

S 번호는 [validation_queries.sql](../validation_queries.sql), 테스트 번호는 [constraint_tests.sql](../constraint_tests.sql)을 가리킨다. 샘플은 [seed_data.sql](../seed_data.sql), 제약 이름은 [schema.sql](../schema.sql) 기준이다.

## 2. 사례 A — 동일 계좌의 출금 차단 경계

신고일 2026-09-12, 차단개시 2026-09-13 00:00:00이라는 샘플에서 출금 요청 금액은 모두 100,000원이다.

| 요청 | 시각 | 판정 코드 | 응답 | 원장 연결 |
| --- | --- | --- | --- | --- |
| 1 | 09-12 23:59:00 | 10(허용) | 0000 | 있음 |
| 2 | 09-13 00:00:01 | 20(차단) | D001 | 없음 |

~~~sql
SELECT r.request_id, r.request_dtm, r.request_amt,
       b.block_start_dtm, k.decision_cd, s.rsp_cd,
       k.txn_unique_no, t.txn_id
FROM channel.chnl_request r
JOIN channel.chnl_block_decision k ON k.request_id = r.request_id
JOIN channel.chnl_response s ON s.request_id = r.request_id
JOIN core_bank.death_block b ON b.cust_no = r.cust_no
LEFT JOIN core_bank.acct_txn t ON t.txn_unique_no = k.txn_unique_no
WHERE r.request_id IN (1, 2)
ORDER BY r.request_id;
~~~

위 SELECT는 S2를 원장까지 확장한 조회이며, 표는 기존 seed의 기대값이다. 실제 Java 판정은 [BlockDecisionService.java](../java/deceased-block-app/src/main/java/kr/doolee/dab/service/BlockDecisionService.java)에서 차단정보 존재 → 차단중 상태 → 효력 시작시각 → 적용 규칙 순으로 결정한다. 규칙 미등록 시 입금은 허용, 출금은 안전측 차단한다.

- CHECK는 신고일 다음 날이라는 **저장 불변식**을 지킨다.
- 서비스는 거래 시각과 시작 시각을 비교해 **거래 판정**을 수행한다.
- 기존 seed는 시작 직전·직후의 간격 사례이고 정확히 00:00:00인 요청은 포함하지 않는다. Java 판정 기준은 시작과 같을 때부터 효력이 발생한다.
- 수신 파일 시각(01:00)보다 차단개시(00:00) 및 샘플 요청(00:00:01)이 앞선다. 이는 경계 조건을 설명하는 합성 데이터이며 실제 수신 지연 중 거래 차단을 보장한 실적이 아니다. 수신 지연·재처리 정책은 후속 설계 대상이다.

## 3. 사례 B — 예외인출에서 잘못된 수취처 및 이중 지급 방지

| 신청ID | 상태 | 신청액 | 적합 서류 / 전체 | 승인 결과가 10인 행 | 지급액 |
| --- | --- | ---: | ---: | ---: | ---: |
| 1 | CMP(완료) | 1,500,000원 | 3/3 | 2 | 1,500,000원 |
| 2 | REJ(반려) | 2,000,000원 | 1/2 | 0 | 0원 |

S6의 샘플 기대값. S7은 신청과 실제 지급의 수취처가 같은지 검증한다.

~~~sql
SELECT q.exc_request_id, q.exc_status_cd, q.request_amt,
       q.payee_id AS requested_payee, y.payee_id AS actual_payee,
       y.payout_amt, t.txn_amt, t.rsp_cd
FROM core_bank.exc_request q
LEFT JOIN core_bank.exc_payout y ON y.exc_request_id = q.exc_request_id
LEFT JOIN core_bank.acct_txn t ON t.txn_unique_no = y.txn_unique_no
ORDER BY q.exc_request_id;
~~~

**제약조건 테스트 9~11**: 미등록 수취처로의 지급 INSERT는 fk_expay_payee로 거부(1452), 등록된 수취처 INSERT는 통과, 동일 신청의 두 번째 지급은 uk_expay_req로 거부(1062). uk_expay_txn 또한 한 거래번호의 중복 지급 연결을 막는다.

이 제약들은 지급 레코드의 무결성만 보장한다. 서로 다른 등록 수취처의 불일치, 신청 계좌와 고객의 소유 관계, 승인 완료 여부, 지급액과 승인금액 일치까지 자동 보장하지 않는다. 현재 S7은 수취처 불일치를 **검출**하는 조회이며, 실제 지급 트랜잭션·상태 전이·금액 교차 검증은 서비스 구현이 필요하다. 제약 테스트는 미리 원장을 INSERT하고 지급 INSERT만 검증하므로 원장 롤백 검증으로 해석하지 않는다.

## 4. 정규화 전후 비교

아래의 '전'은 설계를 설명하기 위해 재구성한 가상의 단일 테이블이다. 과거 버전의 실제 스키마를 의미하지 않는다.

| 정규형 | 분리 전 문제 | 현행 설계 | 얻은 효과 |
| --- | --- | --- | --- |
| 1NF | 신청 행에 서류1/2/3, 승인1/2 등 반복 컬럼 | exc_request → exc_document / exc_approval | 서류·승인 각각의 행 단위 추적 |
| 2NF | 코드 상세의 복합키(그룹, 코드)에 그룹명까지 저장하면 그룹에만 종속 | code_group / code_detail | 그룹 정보 수정의 중복 방지 |
| 3NF | 거래원장에 기관명, 응답문구를 함께 저장 | acct_txn의 코드 → org_code / rsp_code | 코드 정의와 거래 사실 분리 |

의도적 반정규화: acct.balance_amt(현재 잔액), acct_txn.balance_after_amt(거래 직후 스냅샷), death_block.death_report_dt(판정 기준값). 첫째는 S9 대사, 나머지는 시점 보존 및 원천 정정 정책이 중요하다.

## 5. SCD Type 2 — 현재 상태와 상태 이력 분리

고객과 계좌는 현재 상태를 마스터에 저장하고, 이력 테이블은 상태별 유효구간을 보존한다. death_block_hist는 유효구간 대신 차단 조치 이벤트를 저장한다.

~~~mermaid
flowchart LR
  A["정상: [t0, t1)"] --> B["차단: [t1, t2)"] --> C["해제 후 정상: [t2, sentinel)"]
~~~

현재행은 valid_to_dtm = '9999-12-31 23:59:59.999'로 식별한다. uk_cust_hist_current(cust_no, valid_to_dtm), uk_acct_hist_current(acct_no, valid_to_dtm)는 동일 엔터티의 센티널 중복을 막는다. ck_chist_period / ck_ahist_period는 종료가 시작보다 늦게 유지되도록 한다.

~~~sql
-- 임의 시점의 고객 상태 조회: 시작 포함 / 종료 제외
SELECT after_status_cd, valid_from_dtm, valid_to_dtm
FROM core_bank.cust_status_hist
WHERE cust_no = 'C0000000005'
  AND valid_from_dtm <= '2026-09-15 15:00:00'
  AND valid_to_dtm > '2026-09-15 15:00:00';
~~~

현재행의 종료와 새 이력 INSERT, 마스터 상태 UPDATE는 동일 트랜잭션에서 처리하는 것이 설계 원칙이다. UNIQUE는 **최대 한 개**의 현재행만 보장하며 현재행 누락, 과거 구간 겹침/단절은 막지 못한다. S10·S11로 확인하되 S10은 이력 자체가 없는 고객은 찾지 않으므로 전체 고객 LEFT JOIN 검증이 후속 과제다.

## 6. JDBC 트랜잭션과 동시성

~~~mermaid
flowchart TD
  A["TransactionService.execute"] --> B["TxTemplate: setAutoCommit(false)"]
  B --> C["AccountRepository.findByNoForUpdate"]
  C --> D["BlockDecisionService.judge"]
  D --> E{"허용? 잔액 충분?"}
  E -->|예| F["UPDATE acct.balance_amt"]
  F --> G["INSERT acct_txn"]
  G --> H["commit"]
  E -->|아니오| I["BusinessException → rollback"]
  H --> J["별도 트랜잭션: 요청·판정·응답"]
  I --> J
  B -. "직접 SQLException 1213 / 1205: 재시도" .-> B
~~~

근거: [TransactionService](../java/deceased-block-app/src/main/java/kr/doolee/dab/service/TransactionService.java), [TxTemplate](../java/deceased-block-app/src/main/java/kr/doolee/dab/support/TxTemplate.java), [JdbcAccountRepository](../java/deceased-block-app/src/main/java/kr/doolee/dab/repository/jdbc/JdbcAccountRepository.java), [동시성 SQL 실습](../concurrency/README.md).

- 원장부터 INSERT하면 fk_txn_acct 검사 과정의 공유락을 두 트랜잭션이 보유한 채 배타락을 기다리는 교착 사례가 생긴다. 계좌 행을 먼저 FOR UPDATE로 잠그도록 순서를 바꾼다.
- 갱신 손실 방지를 위해 잠금 후 읽은 잔액을 기준으로 계산한다. 잔액 UPDATE와 원장 INSERT를 같은 커넥션에서 커밋한다.
- TxTemplate은 직접 전달된 SQLException(1213/1205 또는 SQLSTATE 40001)을 롤백 후 최초 포함 최대 3번 시도하도록 작성돼 있다. 다만 JDBC 저장소는 SQLException을 DataAccessException(RuntimeException)으로 감싸며, 현행 TxTemplate은 이를 일반 예외 경로로 처리해 재시도가 누락될 수 있다. 저장소 예외의 원인 분류 및 재시도 통합 테스트가 후속 과제다. 업무 거절·무결성 위반은 재시도 대상이 아니다.
- 채널 로그는 업무 커밋/롤백 후 별도 트랜잭션이다. 거절도 저장할 수 있지만 로그 실패 시 업무 결과를 되돌리지 않으므로 로그 유실 가능성이 있다. 시스템 장애 시에는 로그 적재 경로까지 도달하지 않을 수 있다. 감사로그 테이블은 데이터 모델과 seed에 있으며 현행 Java의 모든 조회에 대한 감사 적재가 구현됐다고 주장하지 않는다.
- 거래고유번호 UNIQUE는 중복 저장 방지 장치이지 외부 요청의 재시도에 같은 응답을 재생하는 완전한 멱등성은 아니다.

## 7. 검증 범위와 기여 근거

기존 README에는 MySQL 8.0.46 검증 기록(14개 업무 조회, 12개 제약 테스트 중 11개 거부, 잔액 대사 5/5)이 있다. 위의 확장 SELECT 및 [실행계획 스크립트](../index_validation.sql)는 현재 코드 기반 재현용으로 추가했으며 신규 실행 결과는 아직 기록하지 않았다.

팀 프로젝트 전체 산출물과 개인 기여는 구분한다. [발표 자료](presentation.html)의 역할 표기는 두 팀원 공동이며, cheiwonlee 계정의 동시성 실습·발표 및 통합 기여는 아래 변경 이력에서 확인할 수 있다.

- [동시성 시나리오 보완 커밋](https://github.com/Doo-Lee01/deceased-account-block-db/commit/725b4ec)
- [시연 발표 파일 추가](https://github.com/Doo-Lee01/deceased-account-block-db/commit/72e47b8)
- [Java 구현 및 Pages 통합 PR #1](https://github.com/Doo-Lee01/deceased-account-block-db/pull/1) — 통합 기록이지 전체 Java의 단독 작성 근거는 아니다.

금융 IT·ERP 면접에서는 업무 규칙의 데이터화, 제약과 서비스 검증의 역할 분리, 원장 정합성을 중심으로 설명한다.
