# FoodOrder Infra

로컬 Docker Compose 통합 실행 및 추후 네트워크·보안·DevOps/SRE 실습을 관리하는 저장소.

- 초기 구조: 웹/프록시 → Spring Boot API → PostgreSQL. 동일 오리진, 로컬 우선.
- 기준: [설계 문서](https://github.com/one-project-foodorder/docs)의 ARCHITECTURE.md와 TEST_PLAN.md.
- 현재 단계: 초기화 준비. Compose 파일·컨테이너·프록시 미생성. 제품과 포트 확정 후 실제 실행 절차 기록.
- 사용자 승인 없이 볼륨 삭제, 클라우드 배포, 비용 발생 작업을 수행하지 않는다.
