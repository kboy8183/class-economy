# 우리반 경제생활

HEEJOY 폰트를 사용하는 초등 학급 경제 교육 웹앱입니다. 실제 화폐나 실제 증권은 사용하지 않습니다.

## 구성

- **GitHub Pages**: 정적 웹앱 배포. Vercel 불필요.
- **Supabase Auth**: 교사 이메일 로그인 및 학생 아이디·비밀번호 로그인.
- **Postgres / RLS**: 학생별 기록 분리, 교사 담당 학급 관리.
- **Edge Function**: 담당 교사의 학생 계정 생성·비밀번호 초기화. service_role 키는 서버 환경에서만 사용.
- 외부 프런트엔드 패키지 없이 브라우저 기본 API 사용.

## 기능

학생은 지갑, 거래 내역, 상품 구매 및 수령 상태, 예금·적금 가입/납입/해지, 모의 주식 매수·매도 및 투자 이유를 기록합니다.

교사는 학급 생성, 학생 발급/중지, 개별 월급 설정 및 지급, 세금 징수, 상품과 재고 관리, 주문 전달, 예·적금 상품 판매, 가상 기업 상장, 주가·뉴스 변경, 공지 및 CSV 다운로드를 사용할 수 있습니다.

교사 한 계정당 한 학급을 지원합니다. 학생 아이디는 학급 안에서 유일합니다. 로그인 시 학급 코드가 필요하며 학생 개인 이메일은 사용하지 않습니다. 비밀번호는 Supabase Auth에서 관리하고 앱 DB에는 저장하지 않습니다. 사용자 세션은 브라우저 탭의 sessionStorage에 보관합니다.

## 실행 및 검증

```sh
node --test tests/*.test.mjs
node scripts/serve.mjs
# http://127.0.0.1:4173
node scripts/build.mjs
```

DB 통합 테스트는 PostgreSQL 엔진 PGlite를 사용합니다. `npm install --no-save --ignore-scripts @electric-sql/pglite@0.6.3` 후 `PGLITE_MODULE=@electric-sql/pglite node --test tests/*.test.mjs`로 실행합니다. Windows PowerShell에서는 `$env:PGLITE_MODULE='@electric-sql/pglite'`를 먼저 설정합니다. GitHub Actions는 DB 통합 테스트도 실행합니다. 이 테스트는 Auth 역할·JWT를 모사하며 실제 Supabase 이메일 발송이나 Edge Function의 호스팅 상태를 대신 검증하지 않습니다.

연결 전 ‘학생/교사 화면 둘러보기’는 예시 데이터를 표시하며 저장 작업은 실행하지 않습니다.

## 최초 연결

1. Supabase 새 프로젝트에 `supabase/migrations/`의 SQL 파일을 파일명 순서대로 적용.
2. `supabase/functions/manage-students/index.ts`를 `manage-students`로 배포. 함수 내부에서 Auth 사용자 검증을 수행합니다. 현대 publishable 키 호환을 위해 게이트웨이 JWT 검증은 끄고 내부 검증을 유지합니다.
3. `public/config.js`에 프로젝트 URL 및 **공개 publishable 키** 입력. 서비스 역할·비밀 키는 절대 입력하거나 커밋하지 않습니다.
4. Auth의 사이트 URL과 허용 redirect URL에 GitHub Pages 주소를 등록합니다. 교사 계정 생성은 이메일 인증 후 사용합니다. Supabase 기본 이메일 발송량은 제한될 수 있으므로 실제 교사 다수 운영에는 SMTP 설정을 검토합니다.
5. GitHub Settings → Pages → Source: GitHub Actions. `main` 푸시 시 Pages 워크플로가 배포합니다.
6. 공개 주소에서 선생님 로그인 → 교사 계정 만들기 → 이메일 인증 → 로그인 → 학급 생성 → 학생 발급.

## 금융 규칙

- 잔액과 화폐는 정수입니다. 잔액은 0~10억, 월급·개별 상품 가격은 최대 100만입니다.
- 모든 금전 변경은 DB RPC 트랜잭션에서 검증하고 거래 원장을 남깁니다. 학급 단위 잠금으로 동시 구매/매도 오류를 방지합니다. 요청 UUID 재전송은 같은 작업을 중복 실행하지 않습니다.
- 월급은 학생별 월 1회, `YYYY-MM` 기준입니다. 이미 지급한 학생은 건너뜁니다. 원천징수 세율 0~100%, 정수 미만 세금은 버립니다. 세금 금고는 원천징수·추가 세금 누계입니다.
- 전체 학생 징수 중 한 명이라도 잔액이 부족하면 전체 징수를 취소합니다.
- 예금은 1회 납입, 적금은 가입 즉시 1회 출금하며 이후 정해진 간격마다 직접 납입합니다. 자동 납입·자동 만기 입금은 없습니다.
- 상품 수익률은 **연이율이 아닌 만기 전체 납입 원금 기준**입니다. 적금 필요 횟수는 `ceil(기간/간격)`입니다. 만기 및 납입 횟수를 모두 충족해야 이자를 받습니다. 중도 해지/납입 미완료 시 원금만 지급합니다. 가입 당시 조건을 복사해 확정합니다.
- 주식은 교사가 가격을 정하는 가상 기업입니다. 거래 시 가격 변경을 검사하며 공매도·신용 거래는 지원하지 않습니다. 가상 주식은 실제 회사의 소유권이나 배당 권리를 주지 않습니다.
- 거래 기록 화면/CSV는 최근 최대 500건입니다. 장기 운영 시 페이지네이션·정기 DB 백업을 추가해야 합니다.

## 운영

학생은 별명과 임의 아이디로 등록할 수 있습니다. 실제 개인정보·민감정보 수집을 최소화하고 학교 운영 절차에 맞춰 접근과 보관 기간을 정하세요. 공개 Pages 저장소에는 소스와 공개 API 키만 포함하며 학생 기록과 발급 비밀번호는 포함하지 않습니다.

폰트 저작권과 라이선스: `public/fonts/OFL.txt`.

## 현재 배포

- 웹앱: https://kboy8183.github.io/class-economy/
- 소스: https://github.com/kboy8183/class-economy
- 데이터베이스: `class-economy` · 서울 리전 (`ap-northeast-2`).
- 공개 API 함수는 SECURITY INVOKER이며, 권한을 확인하는 변경 로직은 REST 비공개 스키마에 둡니다.
- 학생용 데이터 테이블 전체에 RLS를 적용하고, 브라우저의 직접 쓰기 권한은 차단했습니다.
- Supabase Free 기본 메일 발송은 프로젝트 팀에 속한 이메일 등으로 제한될 수 있습니다. 다른 선생님에게 서비스를 개방하려면 [사용자 정의 SMTP](https://supabase.com/docs/guides/auth/auth-smtp)를 연결하세요. 학생 발급은 이메일 발송 없이 작동합니다.
- 플랫폼 보안 검사에서 유출 비밀번호 차단 기능이 꺼져 있다고 안내됩니다. 사용 가능한 요금제에서 [비밀번호 보호](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection)를 설정할 수 있습니다. 이 앱의 발급 비밀번호는 10자 이상이며 무작위 생성값을 기본으로 제안합니다.
