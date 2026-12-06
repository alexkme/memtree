# memtree

[English](README.md) | [한국어](README.ko.md)

**맥 메뉴바에서 메모리와 CPU를 보여 주는 아주 가벼운 도구입니다. 앱별 트리맵과 스크립트로 쓸 수 있는 CLI도 있습니다.**

[![Release](https://img.shields.io/github/v/release/alexkme/memtree)](https://github.com/alexkme/memtree/releases)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

<p align="center"><img src="docs/images/treemap.png" alt="앱별 메모리 사용량을 보여 주는 memtree 트리맵" width="720"></p>

메뉴바에는 사용 중인 메모리가 숫자 하나로 표시됩니다. 마우스를 올리면 압력, 스왑, CPU가 나오고, 클릭하면 모든 앱의 트리맵이 열립니다. 칸을 누르면 그 앱의 프로세스까지 내려가 볼 수 있습니다.

```sh
brew tap alexkme/tap && brew trust alexkme/tap && brew install memtree
memtree start
```

macOS 26 이상, Apple Silicon이 필요합니다. Homebrew는 소스에서 빌드하므로 Xcode 26이 필요합니다. Xcode가 없다면 [직접 내려받기](#직접-내려받기)를 쓰세요. Windows 10/11(x64)은 [Windows](#windows)를 보세요.

## 왜 가벼운가

- **작게 만드는 것이 목표입니다.** 유휴 목표는 **메모리 20MB 미만, CPU 0.1% 미만**입니다. 목표일 뿐 보장은 아니며, 실제로 잰 값은 [측정](#측정)에 있습니다.
- **네이티브, 최소 구성.** Electron, Python, 웹뷰를 쓰지 않습니다. 수집은 `host_statistics64`, `sysctl`, `libproc`, `proc_pid_rusage`만 쓰고 `ps`나 `top`은 띄우지 않습니다.
- **돌아가는 것은 메뉴바 앱뿐입니다.** 창을 닫으면 그 화면의 메모리는 해제됩니다.
- **네트워크는 업데이트 확인뿐입니다.** `api.github.com`에 하루 한 번 요청하며 식별 정보는 보내지 않습니다. 설정에서 끌 수 있습니다.

## 무엇을 볼 수 있나

- **활동 모니터와 같은 메모리 숫자.** RSS 합계가 아니라 "사용된 메모리"입니다. 앱별 메모리는 `phys_footprint`이고 헬퍼는 부모 앱으로 합칩니다. [자세히](#메모리-)
- **트리맵 드릴다운.** 상위 20개 앱과 "기타" 칸이 나옵니다. "기타"를 더블클릭하면 다음 묶음, 앱을 더블클릭하면 그 프로세스가 열리고, 프로세스를 더블클릭하면 활동 모니터 같은 상세 창이 뜹니다. 확인 후 종료나 강제 종료도 됩니다. 메모리와 CPU를 바꿔 볼 수 있고 ⌘F로 검색합니다.
- **24시간, 7일 기록.** 1분, 5분 단위 샘플을 디스크에 보관하므로 놓친 급증도 다시 볼 수 있습니다. [자세히](#기록)
- **같은 바이너리의 CLI, JSON 지원.** `status`, `top`, `tree`, `history`, `find`, `diff`, `leak`, `spike`, `pressure`. `--json`은 스키마 v1 객체 하나를 출력합니다. [AI 에이전트](#ai-에이전트)를 보세요.

<p align="center"><img src="docs/images/process-list.png" alt="트리맵에서 연 Google Chrome 프로세스 목록" width="720"></p>

```sh
memtree status                 # 메모리, 압력, 스왑, CPU
memtree top --mem              # 상위 20개 앱 묶음과 기타
memtree tree node --depth 2    # 이름이 맞는 프로세스의 하위 트리
memtree --json status          # 스키마 v1 객체 하나
```

## 설치

### Homebrew (권장)

한 줄로 설치합니다.

```sh
brew tap alexkme/tap && brew trust alexkme/tap && brew install memtree
```

그다음 앱을 켭니다.

```sh
memtree start
```

`memtree start`는 `Memtree.app`을 터미널과 분리해 백그라운드로 실행하고, 이미 실행 중이면 그렇다고 알려 줍니다. `memtree stop`은 앱을 종료합니다.

Homebrew 6부터는 서드파티 tap을 신뢰한다고 알려 줘야 합니다. `brew trust alexkme/tap`이 바로 그 신뢰 선언이며, tap의 모든 formula(앞으로 추가될 것 포함)를 신뢰합니다. formula는 소스에서 빌드하므로 Xcode 26이 필요하고, 결과물에는 다운로드 격리 표시가 붙지 않습니다. `memtree` 명령은 PATH에 연결됩니다.

### 직접 내려받기

[Releases](https://github.com/alexkme/memtree/releases)에서 `Memtree.app.zip`을 받아 풀고 `Memtree.app`을 `/Applications`로 옮깁니다. 앱은 ad-hoc 서명이고 **공증을 받지 않아서** 처음 실행할 때 macOS가 막습니다. 아래 중 하나를 한 번만 하면 됩니다.

```sh
xattr -dr com.apple.quarantine /Applications/Memtree.app
```

또는 앱을 오른쪽 클릭해서 열기를 고르고 확인합니다. 그래도 막히면 시스템 설정의 개인정보 보호 및 보안에서 "그래도 열기"를 누릅니다. 체크섬은 릴리스 페이지의 `SHA256SUMS.txt`에 있습니다. CLI를 PATH에 연결하려면:

```sh
ln -sfn /Applications/Memtree.app/Contents/MacOS/memtree ~/.local/bin/memtree
```

그다음 `memtree start`로 터미널에서 앱을 켤 수 있습니다.

### Windows

Windows 10 또는 11, x64가 필요합니다. [Releases](https://github.com/alexkme/memtree/releases)에서 `memtree-0.2.0-windows-x64-setup.exe`를 받아 실행합니다. `Program Files\memtree`에 설치되고, `memtree`가 PATH에 추가되며, 로그인할 때 UAC 창 없이 관리자 권한으로 트레이 앱을 띄우는 로그온 작업이 등록됩니다. 코드 서명이 없는 빌드라 처음 실행할 때 SmartScreen이 경고할 수 있습니다. "추가 정보"를 누르고 "실행"을 고르세요. 설치 없이 쓰는 `memtree-0.2.0-windows-x64.zip`도 릴리스 페이지에 있습니다. 기능, 빌드 방법, macOS 앱과의 차이는 [windows/README.md](windows/README.md)를 보세요.

### 업데이트

memtree는 하루에 한 번쯤 GitHub에서 새 릴리스가 있는지 확인합니다. 있으면 메뉴에 "Update Available" 항목이 생기고 툴팁에도 표시됩니다. 설정의 About에 있는 "Notify when available"(기본 켜짐)은 그 버전에 시스템 알림을 한 번 띄우려고 하며, 하루 한 번 확인을 끄면 알림도 가지 않습니다. 이 맥에서 잰 ad-hoc 빌드는 권한 대화상자도 배너도 없이 거절되어, 메뉴와 툴팁이 알림으로 남고 설정에는 시스템 설정의 알림에서 memtree를 허용하라는 안내가 나옵니다. 내려받거나 설치하지는 않습니다. `api.github.com`에 요청 한 번을 보내며, User-Agent의 버전 말고는 식별 정보를 보내지 않습니다. 설정의 Updates에서 끌 수 있습니다. Homebrew로 설치했다면 `brew upgrade alexkme/tap/memtree`를 안내하고, 아니면 릴리스 페이지를 엽니다.

```sh
memtree --version         # 설치된 버전을 출력합니다
memtree update-check      # 종료 코드 0 최신, 1 업데이트 있음, 3 확인 실패
```

## 소스에서 빌드

빌드에는 Swift 6.2 이상(Xcode 26)이 필요합니다.

```sh
cd macos
swift test
swift build -c release
make app          # Memtree.app, ad-hoc 서명
make install      # ~/.local/bin/memtree 로 연결
```

`~/.local/bin`이 PATH에 있으면 터미널에서 `memtree`를 쓸 수 있습니다.

```sh
memtree start           # 메뉴바 앱을 백그라운드로 실행 (이미 실행 중이면 알림만)
memtree stop            # 메뉴바 앱 종료
memtree                 # 메뉴바 앱 (이 터미널에 붙어서 실행)
memtree status
memtree top [--mem|--cpu] [--count N] [--group <name>] [--include-members]
memtree find <name|pid> [--count N] [--mem|--cpu] [--since <when>]
memtree diff [--mem|--cpu] [--count N] [--since <when>]
memtree leak [--count N] [--since <when>]
memtree spike [--count N] [--since <when>]
memtree pressure [--since <when>]
memtree tree [pid|name] [--depth N] [--min-mem SIZE] [--sort mem|cpu|pid]
memtree tree --png out.png [--open] [--cpu]
memtree history --1m|--5m [--count N] [--since <when>]
memtree open treemap [mem|cpu]
memtree open tree [PID]
memtree --json status
memtree --version
memtree update-check
memtree --help
```

`--json`은 객체 하나(`schema_version` 1)를 출력합니다. 0.1.2 JSON 형식은 더 이상 나오지 않으며, 예전 형식을 되돌리는 플래그는 없습니다. 바이트는 정수입니다. 묶음이나 프로세스는 `memoryBytes`, 호스트는 `usedBytes`입니다. `top`의 기본은 상위 20개 묶음과 Other 한 줄이고, 구성 프로세스는 `--group`이나 `--include-members`일 때만 넣습니다. `history`의 텍스트와 JSON은 모두 최근 60개 샘플이 기본입니다. 개수는 `--count N`만 씁니다(`0`은 그 구간 전체). `--limit`와 `--all`은 거부됩니다. `update-check`는 새 릴리스가 있으면 여전히 종료 코드 1입니다. 실패가 아닙니다. `data.status`를 보세요. 필드 표는 [docs/cli-json.md](docs/cli-json.md)에 있습니다.

`top --group <name>`은 해당 앱 묶음의 프로세스(인자, 경과 시간 포함)를 나열합니다. 이 목록의 JSON 명령 이름은 `group`입니다.

`tree`는 프로세스 트리를 `PID`, `SELF`, `TOTAL`, `CPU`, `NAME` 머리줄 아래에 열을 맞춰 출력합니다. `--json`에는 머리줄이 없습니다. 숫자 인자는 PID입니다. 그 외 인자는 표시 이름이나 실행 파일 이름과 부분 일치하는 프로세스의 하위 트리를 출력합니다. 형제는 자식을 포함한 합계로 정렬합니다. `--depth 2`는 두 단계까지 보여주고, `--min-mem 50M`은 그보다 작은 하위 트리를 숨깁니다. 읽을 수 없는 값은 `-`입니다. 색은 표준 출력이 터미널일 때만 씁니다. `tree --png`는 지금까지처럼 트리맵 이미지를 만듭니다.

```sh
memtree tree
memtree tree Cursor --depth 2
memtree tree node --depth 2
memtree tree --min-mem 50M --sort cpu
memtree --json tree --depth 2
```

로그인 시 시작은 메뉴에서 켜고 끕니다. `Memtree.app`으로 실행할 때만 등록됩니다. 시스템 설정에서 한 번 더 승인이 필요할 수 있습니다.

## 메뉴바

- 기본 표시는 퍼센트 기호 없는 메모리 정수입니다. 오른쪽 클릭이나 설정에서 그 아래에 CPU를 쌓고, 갱신 주기와 메뉴바 아이콘을 바꿀 수 있습니다.
- 압력은 보통일 때 기본 색, 주의는 주황, 긴급은 빨강입니다.
- 오른쪽 클릭(또는 option-클릭): 업데이트 있음(있을 때), 트리맵 열기, 새로고침, 메모리 / 메모리+CPU, 갱신 간격(5/8/10초), 설정, 업데이트 확인, 로그인 시 시작, 종료.
- 왼쪽 클릭: 트리맵. 이 데스크탑에서 이미 맨 앞에 있으면 닫힙니다. 그렇지 않으면 이 데스크탑으로 가져와 앞으로 둡니다. 전체화면 트리맵은 닫지 않고, 그 창이 있는 데스크탑으로 이동합니다. 다른 모니터의 전체화면도 같습니다.

## 메모리 %

활동 모니터의 "사용된 메모리"와 같은 기준입니다.

- 앱 메모리 = (anonymous internal − purgeable) 페이지
- 사용된 양 = 앱 메모리 + 와이어드 + 압축
- 파일 캐시는 넣지 않습니다
- 분모는 `hw.memsize`입니다
- 메뉴바 숫자는 0.5에서 올림한 정수 %입니다

프로세스 메모리는 RSS가 아니라 `phys_footprint`입니다. 같은 앱 묶음의 헬퍼는 부모 앱으로 합칩니다. 묶음이 없으면 실행 파일 이름, 커널과 루트 데몬은 "시스템"입니다. 가상화 프로세스는 VM으로 표시하고, 부모를 알 수 있으면 그 아래에 둡니다. 값을 읽지 못한 프로세스는 "권한 없음"이고 면적에는 넣지 않습니다.

## 트리맵

기본은 상위 20개와 나머지 "기타"입니다. 설정에서 칸 수를 20, 40, 60, 80, 100으로 고정하거나, 창 면적의 제곱근에 계수를 곱해 맞출 수 있습니다. "기타"를 더블클릭하면 다음 묶음과 새로운 "기타"가 나오고, 뒤로와 브레드크럼으로 올라옵니다. 가장 큰 칸은 왼쪽 위에 두고, 들어가지 않는 이름은 자릅니다. 칸은 창의 왼쪽, 오른쪽, 아래 끝까지 칠하고, 아래 모서리는 창의 곡선을 따릅니다. 선택과 호버도 그 곡선을 따릅니다. 면적을 살짝 압축해 큰 프로세스가 나머지를 밀어내지 않게 하며, 표시되는 크기와 비율은 선형 값을 유지합니다.

제목 표시줄 토글로 메모리와 CPU를 바꿉니다. 불꽃 바로 왼쪽의 일시정지 버튼은 칸, 레이블, 합계를 멈추고 멈춘 시각을 보여 줍니다. 다시 시작하면 최신 샘플을 그리고, 창을 닫으면 일시정지가 풀립니다. 메뉴바와 기록은 계속 샘플링합니다. 그 외에는 트리맵이 4초마다 새로고침됩니다. 불꽃 버튼은 창이 화면에 있는 동안 1초마다 새로고침합니다. 버스트가 켜지면 주황 배경으로 구분되고, 다른 데스크탑에서는 쉬었다가 창을 닫으면 꺼지며, 그 샘플은 기록에 넣지 않습니다. 설정에서 드릴다운, 뒤로 가기, 새로고침의 짧은 애니메이션을 끌 수 있고, 동작 줄이기가 켜져 있으면 애니메이션도 꺼집니다. 그 전환 동안 레이블은 그대로 남습니다. 글꼴 크기는 고정이고, 이름은 더 작은 칸에 맞춰 한 번만 자르며, 칸이 커져서 레이블이 새로 생기거나 작아져서 레이블이 사라질 때만 페이드합니다. 숫자는 전환이 끝날 때 새 값으로 바뀝니다. 모든 칸이 1pt 미만으로만 움직이면 바로 그리므로, 1초 버스트 새로고침이 깜빡이지 않습니다. CPU는 누적 시간의 차이를 경과 시간과 논리 코어 수로 나눈 값이라, 첫 샘플은 비워 둡니다. 프로세스가 둘 이상인 칸은 폭이 되면 이름 옆에 개수를 붙이고, 호버 요약에도 개수를 넣습니다. 칸을 한 번 누르면 선택만 되고, 더블클릭하면 그 묶음의 프로세스가 트리로 열립니다(이름, PID, 사용자, 메모리, CPU, 경과 시간). 트리는 두 단계까지 펼쳐지고, 목록 보기는 없습니다. 메모리와 CPU는 단계마다 자식을 포함한 합계로 정렬합니다. 접힌 부모는 합계를, 펼친 부모는 자기 값과 함께 흐린 회색의 작은 합계를 보여 줍니다. 트리에서 확인 후 프로세스를 종료(SIGTERM)하거나 강제 종료(SIGKILL)할 수 있습니다. 프로세스를 더블클릭하거나 "Get Info"를 고르면 상세 창(전체 경로, 인자, 상위 프로세스, 메모리, 통계, 열린 파일 및 포트, 샘플, 종료)이 열리고, 창이 열려 있는 동안만 2초마다 갱신합니다.

트리맵의 검색(⌘F)은 앱, 헬퍼, 경로, PID, 인자를 찾고, 부모 앱을 헬퍼보다 앞에 둡니다. 프로세스 창의 ⌘F는 트리에서 일치하는 프로세스와 그 조상만 남기고 모두 펼칩니다. 설정(⌘,)은 앱 안에서 열리며, 면적 압축, 칸 수, 메뉴바 아이콘을 다시 실행해도 기억합니다.
Esc는 열려 있는 검색이나 필터를 먼저 닫고, 그다음 프로세스 창을 닫습니다. 마우스 뒤로 버튼(또는 트랙패드 뒤로 스와이프)으로 한 단계 올라갑니다.

프로세스 목록의 열 경계를 드래그하면 너비가 바뀌고, 헤더를 드래그하면 순서가 바뀝니다. 너비와 순서는 다음에 열어도 유지됩니다. 헤더 경계를 더블클릭하면 그 열을 내용에 맞춥니다. 작업 폴더는 목록 열이 아닙니다. 행을 오른쪽 클릭(또는 Control+클릭)하면 복사 메뉴가 나옵니다. PID, 이름, 경로, 전체 명령줄, 하위 트리를 복사할 수 있고, 여러 행을 선택했으면 한 줄에 하나씩 복사합니다. 하위 트리는 `memtree tree`와 같은 글입니다.

상세 창의 출처에는 작업 폴더, launchd까지의 부모 사슬(이름을 누르면 그 프로세스 상세로 이동), 책임 앱, 부모가 launchd일 때의 launchd 라벨(라벨이 없으면 고아), TTY, 수신 대기 포트가 있습니다. 권한 없는 값은 확인 불가로 표시하고 나머지는 그대로 보여 줍니다. 경로, 인자, 작업 폴더 옆의 복사 버튼은 값 전체를 복사합니다. 글자를 드래그한 뒤 ⌘C를 누르면 선택한 부분만, ⌘A는 그 칸 전체를 선택합니다.

설정은 About, Menu Bar, General, Treemap 네 탭입니다. About에는 짧은 소개, 실행 중인 버전, 하루 한 번 업데이트 확인, Notify when available, 그리고 맨 아래 Buy Me a Coffee 버튼이 있습니다. Menu Bar에는 아이콘 24개 중 하나가 있고, General에는 표시와 갱신이 있습니다. Treemap에는 칸 수, 동적 개수, 면적 곡선, 단축키, 애니메이션에 더해 팔레트와 색 모드가 있습니다. 밑줄 친 레이블(Area, Shortcut, Animation, Colors)은 마우스를 올리면 바로 설명 툴팁이 뜨고, 팔레트도 칸마다 어떤 색 기준인지 같은 방식으로 보여 줍니다. Area 슬라이더는 오른쪽으로 갈수록 작은 칸을 키우고 큰 칸을 줄입니다. 옆 숫자는 1.5에서 저장된 지수를 뺀 값이라 저장된 설정은 바뀌지 않습니다. 팔레트는 Current(원래 분류 색), Pastel, Vivid, CVD, Mono, Dark입니다. Category는 종류별 색이고, Distinct는 그룹마다 그 팔레트의 안정적인 색을 줍니다. 합쳐진 Other 칸은 팔레트의 Other 색을 유지합니다. 라이트와 다크는 캔버스 배경만 바꿉니다. 칸 글자는 칸의 밝기에 따라 흰색 또는 어두운색입니다. Other가 아닌 칸을 오른쪽 클릭하면 최대 8개까지 주시할 수 있고, 미리 정한 색과 none, stroke, thick 윤곽을 고릅니다. Color 메뉴와 Treemap 목록에는 그 색의 작은 원반이 붙고, None은 빈 원입니다. 목록은 Treemap 탭에 있습니다. 페이지 밖으로 밀린 주시 그룹은 Other에 들어가지 않고 그 페이지에 남습니다.

설정, 트리맵, 단축키에서 키를 눌러 트리맵 단축키를 지정합니다. 기본값은 없고, 지우기로 끌 수 있습니다. 메뉴바를 왼쪽 클릭한 것과 같습니다. 이 데스크탑으로 가져오고, 이미 맨 앞이면 닫고, 전체화면이면 그 데스크탑으로 이동합니다.

<p align="center"><img src="docs/images/settings.png" alt="메뉴바, 트리맵, 업데이트 옵션이 있는 memtree 설정 창" width="400"></p>

```
memtree://treemap
memtree://treemap/mem
memtree://treemap/cpu
memtree://tree
memtree://tree/123
```

`memtree open treemap [mem|cpu]`와 `memtree open tree [PID]`는 이 링크를 엽니다. 앱이 꺼져 있으면 실행합니다. `mem`은 메모리 기준 트리맵입니다. 알 수 없는 경로는 아무 말도 없이 메모리 트리맵을 엽니다. `memtree://tree/PID`는 전체 프로세스 목록을 열고, 그 프로세스의 조상을 펼친 뒤 선택합니다. 실행 중이 아닌 PID도 전체 목록을 엽니다.

## 기록

1분 샘플 1440개(24시간), 5분 샘플 2016개(7일)를 메모리에 두고 같은 크기의 `history.bin`에 덮어 씁니다. 위치는 사용자 Application Support의 `memtree` 디렉터리입니다. 슬립으로 비는 구간은 5분 평균에 섞지 않습니다. 메뉴바 앱이 깨어나면 숫자를 바로 다시 읽습니다. `memtree history`는 `--count`를 주지 않으면 최근 60개를 출력합니다.

같은 디렉터리의 `groups.bin`은 상위 20개 그룹의 별도 시계열입니다. 메뉴바 앱이 약 5분마다 한 점을 기록합니다(32MiB 이상이거나 CPU 3% 이상인 그룹, Kmax 25, CPU 합집합 없음, 1분 그룹 버킷 없음, 5분 샘플 2016개 / 7일). 경로와 인자는 저장하지 않습니다. `find`, `diff`, `leak`, `spike`가 이 파일을 읽습니다. 파일이 없어도 그 명령은 실패하지 않습니다. [docs/group-series.md](docs/group-series.md)를 보세요.

## 측정

**v0.1.0** 릴리스 바이너리를, 창을 열기 전이자 첫 업데이트 확인 전에 `footprint`의 phys_footprint로 잰 초기 값입니다. 한 대의 기계(Apple Silicon, 64GB)에서 쟀고, v0.1.1에서는 아직 다시 재지 않았습니다. 약속이 아니라 한 시점의 기록으로 봐 주세요.

| 상태 | phys_footprint | CPU |
| --- | --- | --- |
| 유휴, 메뉴바만 | 13–14MB | 0.0%. 측정 도중 0.1%가 한 번 보였습니다 |
| 트리맵을 연 직후 | 27–36MB | 프로세스 목록을 읽는 동안 잠시 올라갑니다 |
| 트리맵을 닫은 뒤 | 약 30–34MB | 곧 0%대 |
| CLI 한 번 | 끝나고 프로세스가 없습니다 | |

유휴 목표는 20MB 미만, CPU 0.1% 미만입니다. 창을 한 번 연 뒤에는 목록 문자열과 그래픽 버퍼가 남아 있어서 메모리가 바로 13MB로 돌아가지 않습니다.

## AI 에이전트

[skills/memtree/SKILL.md](skills/memtree/SKILL.md)를 따르세요. `--json`을 넘긴 뒤 숫자보다 `ok`를 먼저 봅니다. 필드 표는 [docs/cli-json.md](docs/cli-json.md)에 있습니다.

`memtree mcp`는 stdio로 MCP를 말하고, 클라이언트가 파이프를 닫으면 끝납니다. 메뉴바 앱을 켜지 않습니다. 도구 결과는 `--json`과 같은 schema v1 envelope입니다. `start`, `stop`, `open`은 도구가 아닙니다.

Claude Desktop(`claude_desktop_config.json`)과 Cursor(`mcp.json`):

```json
{
  "mcpServers": {
    "memtree": {
      "command": "memtree",
      "args": ["mcp"]
    }
  }
}
```

윈도우는 `command`에 설치 경로를 적습니다. 예: `"C:\\Program Files\\memtree\\memtree.exe"`. 환경 변수는 필요 없습니다. 윈도우는 `group`과 `tree`를 올리지 않습니다.

## 릴리스

관리자용 절차는 [docs/RELEASING.md](docs/RELEASING.md)(영문)를 보세요.

## Buy me a coffee

이 도구가 도움이 되면 [Buy me a coffee](https://buymeacoffee.com/alexkme)로 커피 한 잔을 살 수 있습니다. 같은 링크가 설정의 About 맨 아래 버튼입니다.

## 라이선스

MIT. `LICENSE`를 보세요.
