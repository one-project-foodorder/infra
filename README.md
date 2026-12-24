# FoodOrder Infra

로컬 Docker Compose 통합 실행 및 추후 네트워크·보안·DevOps/SRE 실습을 관리하는 저장소.

- 초기 구조: Caddy 웹/프록시 → Spring Boot API → PostgreSQL 18. 동일 오리진, 로컬 우선.
- 기준: [설계 문서](https://github.com/one-project-foodorder/docs)의 ARCHITECTURE.md와 TEST_PLAN.md.
- 현재 단계: 초기화 준비. Compose 파일·컨테이너·프록시 미생성. ADR-12 제품 및 포트 확정; 실제 실행 절차는 초기화 후 기록.
- 사용자 승인 없이 볼륨 삭제, 클라우드 배포, 비용 발생 작업을 수행하지 않는다.

## 로컬 개발 및 통합 포트 (ADR-12)

| 구성 | 호스트 접속 | 컨테이너 / 비고 |
|---|---|---|
| Vite 직접 실행 | 127.0.0.1:5173 | /api → 백엔드 8080 |
| Backend 직접 실행 | 127.0.0.1:8080 | 개발 DB 연결 |
| 개발 PostgreSQL 18 | 127.0.0.1:5433 | 내부 5432, 기존 호스트 5432 보존 |
| 통합 Caddy 웹 | 127.0.0.1:8081 | 유일한 기본 호스트 진입점 |
| 통합 Backend / DB | 기본 비공개 | 내부 서비스명으로 연결 |

정확한 이미지 패치 태그 및 ARM64/AMD64 지원을 실제 초기화 때 확인한다. PostgreSQL 18 공식 이미지의 named volume은 `/var/lib/postgresql`에 마운트한다. 기존 DB 또는 다른 프로젝트 컨테이너는 변경하지 않으며 Compose 실행/데이터 보존은 아직 검증하지 않았다.
