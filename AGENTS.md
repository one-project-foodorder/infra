# AGENTS.md — infra

적용: infra 전체. ../AGENTS.md 및 중앙 [docs](https://github.com/one-project-foodorder/docs)의 ARCHITECTURE/TEST_PLAN을 기준으로 작업. 독립 클론에서는 설계와 FE/BE 참조 버전을 확인한다.

- Local 우선: FE/BE 직접 실행 + Docker PostgreSQL. 통합 Compose에서 단일 웹 진입점, 동일 오리진 API 프록시, DB 내부 연결·health·영속 데이터 유지. ADR-12: Caddy, PostgreSQL 18, 로컬 DB 127.0.0.1:5433 → 5432, 통합 웹 127.0.0.1:8081. 통합 BE/DB는 기본 내부 연결. 정확한 이미지 태그와 실제 실행은 초기화 시 검증.
- env 자리표시자와 명시 이미지 태그, 상대 경로 사용. 실제 키/비밀번호/인증서/토큰/실개인정보를 Git이나 로그에 넣지 않는다. 필요 최소 포트 공개 및 접근.
- Local, Compose, Testcontainers PostgreSQL 환경 분리. 자동 테스트가 개발 DB/볼륨에 접근하거나 삭제하지 않도록 검증. 다른 프로젝트 컨테이너/네트워크/볼륨 및 시스템 설정 변경 금지.
- Windows 검증과 Mac mini 추후 검증 구분. 실제 실행 명령, health, API 연결, DB 재시작 보존, FE/BE 커밋/태그, 오류를 기록.
- MVP에 추가 AWS 배포/Kubernetes/Redis/Kafka/Terraform 등 후속 실습을 미리 도입하지 않는다. 승인된 실험 범위와 안정 기준선 분리.
- 볼륨 제거, 네트워크/보안 설정, 배포/비용, 신규 외부 서비스는 사용자 승인 전 수행 금지. 다른 저장소 변경/무단 커밋·푸시·병합 금지. 실행 및 미실행 검증을 정확히 보고한다.
