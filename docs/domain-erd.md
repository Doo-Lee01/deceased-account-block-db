# 도메인별 ERD 탐색 가이드

[전체 README](../README.md) · [설계 근거](design-evidence.md)

기존 [전체 ERD](erd-overview.png)와 [7개 탭 논리 ERD 원본](logical-erd.drawio)을 보존하고, 업무를 이해하기 위한 핵심 관계를 분리했다. 아래 Mermaid는 전체 컬럼 및 68개 FK를 모두 복제한 물리 ERD가 아니다. FK 정의는 [schema.sql](../schema.sql), 전체 관계와 컬럼은 원본 ERD 및 [데이터 사전](../data-dictionary.xlsx)을 참고한다.

## 전체 스키마 구조

~~~mermaid
flowchart LR
  EXT["대외계 · 3"] -->|"매칭 결과, 논리 참조"| CORE["계정계 · 15"]
  CH["채널계 · 3"] -->|"거래 요청, 논리 참조"| CORE
  CORE -->|"판정 결과"| CH
  CORE -->|"업무·집계 데이터"| INFO["정보계 · 4"]
  COMM["공통 · 5"] --> EXT
  COMM --> CORE
  COMM --> CH
  COMM --> INFO
~~~

동일 MySQL 서버 안의 스키마 분리이며, 물리 분산 시스템을 구현한 것은 아니다. 공통 코드와 영업일에는 스키마를 넘는 실제 FK가 있다.

## 계정계 — 고객, 차단, 계좌, 원장

![계정계 전체 ERD](erd-core.png)

~~~mermaid
erDiagram
    CUST ||--o{ ACCT : owns
    CUST ||--o{ CUST_STATUS_HIST : tracks
    ACCT ||--o{ ACCT_STATUS_HIST : tracks
    ACCT ||--o{ ACCT_TXN : posts
    CUST ||--o| DEATH_BLOCK : blocks
    DEATH_BLOCK ||--o{ DEATH_BLOCK_HIST : actions
    ACCT ||--o{ AUTO_TRANSFER : schedules
    AUTO_TRANSFER ||--o{ AUTO_TRANSFER_RESULT : records
~~~

block_rule은 거래유형·방향·기간으로 조회하는 정책 테이블이다. 고객 한 명당 차단 마스터 최대 한 건, 과거 조치는 death_block_hist로 관리한다.

## 계정계 — 예외인출

~~~mermaid
erDiagram
    CUST ||--o{ EXC_REQUEST : requests
    ACCT ||--o{ EXC_REQUEST : source
    PAYEE_REGISTRY ||--o{ EXC_REQUEST : designated
    EXC_REQUEST ||--o{ EXC_DOCUMENT : documents
    EXC_REQUEST ||--o{ EXC_APPROVAL : approvals
    EXC_REQUEST ||--o| EXC_PAYOUT : pays
    PAYEE_REGISTRY ||--o{ EXC_PAYOUT : receives
    ACCT_TXN ||--o| EXC_PAYOUT : ledger
~~~

신청에 서류 및 승인 여러 건, 지급 최대 한 건. 등록 수취처 FK와 신청/거래별 UNIQUE가 중복 지급을 방지한다. 신청·실제 지급 수취처 일치는 S7에서 별도로 확인한다.

## 대외계 — 수신과 매칭

~~~mermaid
erDiagram
    EXT_DEATH_FILE ||--o{ EXT_DEATH_RECORD : contains
~~~

ext_inquiry_log는 독립 조회 기록이다. ext_death_record.matched_cust_no → cust.cust_no 및 death_block.source_record_id → ext_death_record.death_record_id는 논리 참조로, 물리 FK가 아니다.

## 채널계 — 요청, 판정, 응답

~~~mermaid
erDiagram
    CHNL_REQUEST ||--o| CHNL_BLOCK_DECISION : decides
    CHNL_REQUEST ||--o| CHNL_RESPONSE : responds
~~~

존재하지 않는 고객/계좌 요청도 남길 수 있도록 요청의 고객·계좌번호는 논리 참조다. 판정의 적용 규칙 및 원장 거래번호도 논리 참조이다.

## 정보계 · 공통

~~~mermaid
erDiagram
    CODE_GROUP ||--o{ CODE_DETAIL : defines
    BIZ_CALENDAR ||--o{ STAT_BLOCK_DAILY : dates
    BIZ_CALENDAR ||--o| STAT_EXCEPTION_DAILY : dates
    BIZ_CALENDAR ||--o| STAT_MISMATCH : dates
    RSP_CODE ||--o{ AUDIT_DEATH_ACCESS : result
~~~

audit_death_access.target_cust_no는 대상 삭제 여부와 별개로 감사 기록을 유지하는 논리 참조다. org_code 및 rsp_code는 여러 계층에서 공통 참조된다. 각 스키마의 코드 컬럼은 생성컬럼으로 그룹을 고정하고 복합 FK로 코드 유효성을 검증한다.

## 도메인별 테이블 인벤토리 (30개)

| 스키마 | 테이블 |
| --- | --- |
| comm_code (5) | code_group, code_detail, rsp_code, org_code, biz_calendar |
| ext_link (3) | ext_death_file, ext_death_record, ext_inquiry_log |
| core_bank (15) | cust, cust_status_hist, acct, acct_status_hist, acct_txn, death_block, death_block_hist, block_rule, auto_transfer, auto_transfer_result, payee_registry, exc_request, exc_document, exc_approval, exc_payout |
| channel (3) | chnl_request, chnl_response, chnl_block_decision |
| info_mart (4) | audit_death_access, stat_block_daily, stat_exception_daily, stat_mismatch |
