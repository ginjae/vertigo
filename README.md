<img src="Resources/AppIcon.png" width="128" alt="Vertigo 앱 아이콘">

# Vertigo

오늘의 할 일을 적고 하루의 시간표에 배치하는 macOS 앱입니다.

## 주요 기능

- **할 일 관리**: 소요 시간과 분류를 선택해 추가하고, 완료 여부를 체크합니다.
- **시간 배치**: 타임라인에 드래그해 15분 단위로 배치합니다. 서로 겹치는 일정은 방지합니다.
- **고정 할 일**: 식사·수업처럼 반복되는 일을 매일 또는 선택한 요일에 자동으로 배치합니다.
- **분류 꾸미기**: 분류의 이름·아이콘·색상을 설정합니다.
- **하루 한눈에 보기**: 날짜별 계획, 완료 현황, 배치한 시간과 현재 시각을 확인합니다. 라이트·다크 모드를 지원합니다.

## 사용 방법

할 일을 입력하고 **Enter**를 눌러 추가한 뒤, 오른쪽 타임라인으로 끌어 놓으세요. 항목의 이름을 클릭하거나 시간 블록을 더블클릭하면 수정할 수 있습니다. 원형 버튼으로 완료 여부를 바꿉니다.

시간 배치를 해제하려면 항목을 왼쪽 **배치할 일** 쪽으로 끌어 나타나는 점선 카드 안에 놓으세요. 반복 일정은 상단 **고정 할 일 관리**, 분류는 타임라인 범례 옆 **연필 아이콘**에서 관리합니다.

## 설치 및 빌드

macOS 14 이상에서 실행됩니다. Apple Silicon·Intel Mac 공용입니다. [최신 릴리스](https://github.com/ginjae/vertigo/releases/latest)에서 앱 ZIP을 내려받아 압축을 풀고, `Vertigo.app`을 **응용 프로그램** 폴더로 옮겨 사용하세요.

현재 배포본은 Developer ID 서명과 Apple 공증이 없는 자체 서명 앱입니다. 최초 실행이 차단되면 [Apple의 앱 실행 안내](https://support.apple.com/ko-kr/102445)를 참고하세요.

직접 빌드하려면 Swift 6 이상과 macOS 26 이상 SDK가 필요합니다(Xcode 26 이상).

```bash
./scripts/bundle.sh
open build/Vertigo.app
```

테스트는 `swift test`로 실행합니다.

## 데이터 저장

계획은 Mac에 자동 저장됩니다. 백업할 때는 아래 파일을 복사하세요.

```text
~/Library/Application Support/Vertigo/plans.json
```
