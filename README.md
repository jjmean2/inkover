# Inkover

macOS 기본 스크린샷에 주석을 다는 메뉴 막대 앱. 화면을 직접 캡처하지 않으므로 화면 기록 권한이 필요 없고,
App Sandbox 에 네트워크 권한을 넣지 않아 이미지를 외부로 보낼 수 없다.

## 설치

```sh
brew install jjmean2/tap/inkover
brew services start inkover   # 지금 실행하고 로그인할 때마다 자동 실행
```

소스를 받아 그 자리에서 빌드하므로 Xcode 나 Command Line Tools 가 필요하다. macOS 13 이상.

## 사용

1. `⌃⇧⌘4` 로 캡처해 클립보드에 넣는다.
2. `⌃⇧⌘A` 로 연다. (처음에 클립보드 접근을 묻는 창이 나올 수 있다)
3. 주석을 달고 `⌘C` 로 복사하거나 `⌘S` 로 저장한다.

이미지 파일은 창에 끌어 놓거나 Finder 의 "다음으로 열기"로 연다.

| 키 | 동작 | 키 | 동작 |
|---|---|---|---|
| V | 선택 | N | 번호 |
| A | 화살표 | P | 픽셀화 |
| L | 선 | B | 블러 |
| R | 사각형 | X | 단색으로 가리기 |
| O | 원 | C | 자르기 (↩ 적용) |
| T | 텍스트 (esc 완료) | 1–7 | 색 |
| H | 형광펜 | [ ] | 크기 |

- **여러 개 선택**: 선택 도구에서 빈 곳을 드래그하거나 `⇧` 클릭, 전부는 `⌘A`. 이동·삭제·색·크기가 함께 적용된다.
- **작업 영역 확장**: 주석이 이미지 밖으로 나가면 그만큼 넓어지고 가장자리 색으로 채운다.
- **내용에 맞춤**: 자르기 영역이나 사각형·형광펜·픽셀화·블러·가리기를 대충 잡고 `F` 를 누르면 내용의 경계에 맞춘다.
- `⇧` 드래그: 정사각형, 45° 단위 선
- `⌘` 드래그: 다른 도구를 쓰는 중에도 기존 주석 옮기기
- 방금 그린 주석은 선택된 상태라 색·크기를 바꾸면 그 주석에 적용된다. `esc` 로 선택을 풀면 다음 주석부터 적용된다.
- 방향키: 선택한 주석 1pt 이동 (`⇧` 는 10pt), `⌫`: 삭제
- 비밀번호 같은 정보는 픽셀화·블러 대신 **단색으로 가리기**를 쓴다. 흐린 글자는 복원될 수 있다.

## 개발

```sh
swift test
./scripts/bundle.sh && open build/Inkover.app
```

## 새 버전 배포

1. `Resources/Info.plist` 의 `CFBundleShortVersionString` 을 올리고 커밋한 뒤 `vX.Y.Z` 태그를 push 한다.
2. [homebrew-tap](https://github.com/jjmean2/homebrew-tap) 의 `Formula/inkover.rb` 에서 `tag` 와 `revision` 을 바꾼다.
3. 쓰는 쪽에서는 `brew update && brew upgrade inkover` 후 `brew services restart inkover`

## 라이선스

[MIT](LICENSE)
