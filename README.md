# FoodOrder Infra

로컬 Docker Compose 통합 실행 및 추후 네트워크·보안·DevOps/SRE 실습을 관리하는 저장소.

- 초기 구조: Caddy 웹/프록시 → Spring Boot API → PostgreSQL 18. 동일 오리진, 로컬 우선.
- 기준: [설계 문서](https://github.com/one-project-foodorder/docs)의 ARCHITECTURE.md와 TEST_PLAN.md.
- 현재 단계: Compose 파일 2개 및 Caddy 설정 작성 완료. CLI config 검증 통과 및 Mac 일반 터미널에서 초기 통합 HTTP 성공/미구현 API HTTP 403 확인. 현재 에이전트의 Docker 접근은 제한됨.
- 사용자 승인 없이 볼륨 삭제, 클라우드 배포, 비용 발생 작업을 수행하지 않는다.

## 로컬 개발 및 통합 포트 (ADR-12)

| 구성 | 호스트 접속 | 컨테이너 / 비고 |
|---|---|---|
| Vite 직접 실행 | 127.0.0.1:5173 | /api → 백엔드 8080 |
| Backend 직접 실행 | 127.0.0.1:8080 | 개발 DB 연결 |
| 개발 PostgreSQL 18 | 127.0.0.1:5433 | 내부 5432, 기존 호스트 5432 보존 |
| 통합 Caddy 웹 | 127.0.0.1:8081 | 유일한 기본 호스트 진입점 |
| 통합 Backend / DB | 기본 비공개 | 내부 서비스명으로 연결 |

초기 이미지: postgres:18.7-bookworm, eclipse-temurin:21.0.12_8-jre-noble, caddy:2.10.2-alpine. Mac 일반 터미널 실행 성공, Windows AMD64 실행은 별도 검증 필요. PostgreSQL 18 공식 이미지의 named volume은 `/var/lib/postgresql`에 마운트한다. 기존 DB 또는 다른 프로젝트 컨테이너는 변경하지 않으며 초기 Compose 실행 확인, 데이터 재시작 보존은 아직 검증하지 않았다.

## 초기 실행 (일반 터미널)

- `.env.example`을 참고하여 추측하기 어려운 로컬 전용 비밀번호의 `.env`를 준비한다. Mac 로컬 실행 도우미는 기존 파일이 없을 때만 무작위 비밀번호를 생성한다.
- 개발 DB: `docker compose --env-file .env -f compose.local.yml up -d --wait db`
- 통합: frontend `dist/` 및 backend `build/libs/foodorder-backend.jar` 빌드 후 `docker compose --env-file .env --env-file .env.auth-integrated -f compose.yml up -d --wait`. 인증 도입 갱신은 아래 전용 검증 스크립트 사용.
- 개발/통합 Compose 프로젝트는 각각 `foodorder-local`, `foodorder-integrated`이며 볼륨을 공유하지 않는다. 통합 구성은 빌드 산출물을 읽기 전용으로 마운트하며 초기 로컬 검증에 한정한다. Docker 이미지로 소스를 직접 빌드하는 방식은 추후 적용한다.
- 중지: 해당 Compose 파일을 지정해 `docker compose ... stop` 실행. 볼륨 삭제 명령은 사용하지 않는다.

2026-12-24 초기 검증: 사용자 Mac 일반 터미널의 bootstrap 스크립트 결과 웹 HTTP OK, 미구현 API 403. 보안 업데이트 이후 사용자 Mac 터미널에서 DB/BE healthy, Caddy Up, HTTP 200 및 API 403 재확인 완료. DB 재시작 보존, Windows 실행은 후속 검증 대상으로 남긴다.

## 인증 모듈 통합 검증 (A01~A07)

- 통합 전용 `.env.auth-integrated`의 `FOODORDER_JWT_KEY_BASE64`는 32바이트 이상 랜덤 Base64, Git 제외/0600 권한. backend 로컬 키와 분리하고 실제 값을 공유하지 않는다. Compose는 통합 전용 Refresh/CSRF 쿠키 이름을 지정하며 127.0.0.1:8081 Origin만 허용한다. HTTP Secure=false는 로컬 전용이다.
- Mac에서 `bash scripts/verify-auth-integrated-mac.sh` 실행: 중지된 기존 통합 DB도 포함해 프로젝트/볼륨/내부 포트 확인(검증된 컨테이너만 시작, 없으면 중단) 및 Flyway 이력 사전 확인→비공개 pg_dump 및 검증→통합 web/backend만 중지→Java 21 bootJar 및 SQL 비교→백엔드/웹만 재생성→Flyway 1~5/18테이블/189컬럼 확인→실제 HTTP 회귀 검증. 기존 DB 컨테이너/볼륨 ID 보존, 개발 DB와 타 프로젝트 미접촉. 에러 시 자동 DB 복원/볼륨 삭제를 하지 않고 중단; 백업 및 기존 JAR 보존. 실패 시 로그를 확인한 뒤 재시도/복구를 협의한다.
- HTTP 검증만 재실행: `python3 scripts/auth-http-smoke.py`. 동일 오리진 실제 A01~A07, 프록시/SPA fallback, Refresh 회전·재사용·타 세션 격리 및 로그아웃 검증. 가상 계정이 하나 추가되고 종료 이력 보존(삭제하지 않음). 출력에는 토큰/키/사용자 입력 원문을 기록하지 않는다.
- 실제 Postman 검증은 docs/postman 안내 참조. 위 Python HTTP smoke와 구분한다.

- 2026-12-26 Mac mini 검증 PASS: 기존 통합 DB 컨테이너/볼륨 보존, Flyway 1~5/18테이블/189컬럼, DB/BE/web healthy, 실제 HTTP 64/64, Postman Desktop 로컬 16개 요청/33개 assertion(실패·오류·건너뜀 0). 비공개 백업 및 이전 JAR 보존. Windows 및 브라우저 인증 UI는 별도 검증.
