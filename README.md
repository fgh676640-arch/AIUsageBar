# AIUsageBar — ChatGPT · Claude · Gemini 사용량 모니터 (macOS)

ChatGPT, Claude, Gemini의 **5시간 사용량**, **일주일 사용량**, 그리고 각 구간의 **초기화 시간(카운트다운 + 정확한 시각)**을 Mac 상단 메뉴바와 독립 대시보드 창에서 한눈에 확인할 수 있는 네이티브 SwiftUI macOS 앱입니다.

## 주요 기능

- **상단 메뉴바 + 독립 대시보드 창**
  - 평소에는 Mac 상단 메뉴바에 조용히 상주하며 남은 사용량(%)을 실시간으로 표시합니다.
  - 팝오버에서 **독립 대시보드 창**을 열면 원형 게이지와 상세 바 그래프로 3개 서비스를 한 화면에서 확인할 수 있습니다.
- **5시간 / 일주일 사용량 및 초기화 시각 표시**
  - 각 서비스별로 **5시간 사용량**과 **일주일 사용량**을 모두 표시합니다.
  - 초기화 시간은 **남은 시간 카운트다운**과 **정확한 로컬 시각**을 함께 보여줍니다. (예: `2시간 14분 후 · 오늘 오후 5:30`, `3일 5시간 후 · 12월 15일 (화) 오전 9:00`)
  - 상단/하단 토글로 **남은 사용량(% 남음)** / **사용한 양(% 사용)** 표시 기준을 즉시 전환할 수 있습니다.
- **앱 내 웹 로그인 (로컬 전용 세션)**
  - ChatGPT(`chatgpt.com`), Claude(`claude.ai`), Gemini(`gemini.google.com`) 계정을 앱 내 브라우저 창에서 직접 로그인합니다.
  - 각 서비스는 macOS 14+의 격리된 영구 `WKWebsiteDataStore`에 로컬 보관되며, 외부 서버로 쿠키나 계정 정보를 전송하지 않습니다.
- **자동 새로고침 & 알림**
  - 설정한 주기(1분 ~ 15분, 기본 5분) 및 Mac 잠자기 해제 시 자동으로 사용량을 갱신합니다.
  - 잔여량이 15% 이하로 떨어지거나 사용량이 초기화되면 macOS 알림을 받을 수 있습니다.
  - 로그인 전 UI를 미리 살펴볼 수 있는 **미리보기(데모) 모드**를 지원합니다.

## 요구 사항

- **macOS 14.0 (Sonoma) 이상**
- **Xcode Command Line Tools** (`xcode-select --install`) 또는 Xcode 15+

## 빌드 및 설치 방법 (Mac에서 실행)

터미널에서 `AIUsageBar` 폴더로 이동한 뒤 아래 명령을 실행하세요.

```bash
# 1) .app 번들 빌드만 실행 (build/AIUsageBar.app 생성)
./scripts/build_app.sh

# 2) 빌드 후 /Applications 에 설치하고 바로 실행
./scripts/build_app.sh --install --open

# 3) 드래그 설치용 .dmg 이미지 생성 (build/AIUsageBar-1.0.0.dmg 생성)
./scripts/build_dmg.sh
```

### GitHub Actions로 `.dmg` 자동 빌드하기

Mac에서 직접 빌드하지 않고 GitHub에서 `.dmg` 파일을 받고 싶다면 이 폴더를 GitHub 저장소에 푸시하세요. [.github/workflows/build-dmg.yml](.github/workflows/build-dmg.yml)이 `macos-15` 러너에서 자동으로 테스트 및 `AIUsageBar-1.0.0.dmg` 빌드를 수행하고, **Actions → Artifacts**에서 다운로드할 수 있게 업로드합니다. (`v1.0.0` 같은 태그를 푸시하면 Release에도 자동 첨부됩니다.)

또는 단위 테스트를 먼저 실행하려면:

```bash
swift test
```

## 프로젝트 구조

```text
AIUsageBar/
├── Package.swift
├── scripts/
│   ├── build_app.sh              # macOS .app 번들 빌드/설치 스크립트
│   └── generate_icon.swift       # 앱 아이콘(.icns) 자동 생성기
├── Sources/
│   ├── AIUsageCore/              # 순수 Foundation 코어 로직 (테스트 가능)
│   │   ├── Models/UsageModels.swift
│   │   ├── Formatters/ResetTimeFormatter.swift
│   │   ├── Parsers/
│   │   │   ├── ChatGPTUsageParser.swift
│   │   │   ├── ClaudeUsageParser.swift
│   │   │   └── GeminiUsageParser.swift
│   │   └── Demo/DemoUsageProvider.swift
│   └── AIUsageBar/               # macOS SwiftUI / AppKit / WebKit 앱
│       ├── App/AIUsageBarApp.swift
│       ├── Store/UsageStore.swift
│       ├── WebAuth/
│       │   ├── WebSessionStore.swift
│       │   ├── WebUsageFetcher.swift
│       │   └── ProviderLoginSheetView.swift
│       └── Views/
│           ├── MenuBarLabelView.swift
│           ├── MenuBarPopoverView.swift
│           ├── DashboardWindowView.swift
│           ├── QuotaMeterComponents.swift
│           └── SettingsView.swift
└── Tests/
    └── AIUsageCoreTests/AIUsageCoreTests.swift
```

## 참고 사항

- ChatGPT, Claude, Gemini 모두 소비자 구독 플랜용 공식 공개 사용량 REST API가 별도로 존재하지 않아, 사용자가 앱 내에서 직접 로그인한 웹 세션을 통해 각 서비스의 사용량 화면이 호출하는 내부 엔드포인트(`/backend-api/wham/usage`, `/api/organizations/{id}/usage`, `gemini.google.com/usage` GraphQL 및 DOM 폴백)에서 사용량을 읽어옵니다.
- 서비스 측 웹 API 스키마가 변경될 경우 해당 파서(`Sources/AIUsageCore/Parsers/`)만 수정하면 됩니다.
- 일부 플랜(예: ChatGPT Pro / Team)은 5시간 제한 없이 주간 제한만 제공할 수 있으며, 이 경우 주간 사용량과 초기화 시각이 정상 표시됩니다.
