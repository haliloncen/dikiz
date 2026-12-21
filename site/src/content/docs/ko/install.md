---
title: "{app} 앱 설치하기"
description: 앱을 다운로드해 응용 프로그램 폴더로 옮기고 한 번 엽니다.
section: start
order: 1
---

## 필요한 것

- macOS {macos} 이상이 설치된 Apple 실리콘 Mac.
- 처음 실행한 뒤 [확장 프로그램을 켤](/docs/enable-extensions/) 몇 분의 시간.

## 디스크 이미지 다운로드하기

1. [홈페이지](/#install)에서 디스크 이미지(DMG)를 다운로드합니다. 모든 버전과 체크섬은 [GitHub의 릴리스 페이지](https://github.com/haliloncen/dikiz/releases)에도 있습니다.
2. 디스크 이미지를 열고 {app} 앱을 **응용 프로그램** 폴더로 드래그합니다.
3. 디스크 이미지를 추출합니다.

{app} 앱은 Apple의 검사와 공증을 거쳤고 Developer ID 서명도 들어 있어, Gatekeeper가 경고 없이 실행을 허용합니다.

## Homebrew로 설치하기

```sh
brew install --cask {tap}
```

{app} 앱은 스스로 업데이트하므로, `--greedy`를 붙이지 않으면 `brew upgrade`가 건너뜁니다. [업데이트](/docs/updates/)를 참고하세요.

## 한 번 열기

응용 프로그램 폴더에서 {app} 앱을 엽니다. macOS는 앱을 처음 열 때 훑어보기 확장 프로그램을 등록하므로, 앱을 계속 실행해 둘 필요는 없습니다. 앱에서는 설정을 바꾸고, 어떤 파일에 어떤 미리보기가 응답하는지 확인할 수 있습니다.

그런 다음 시스템 설정에서 [확장 프로그램을 켜세요](/docs/enable-extensions/).

> [!TIP]
> {app} 앱은 응용 프로그램 폴더에 두세요. macOS는 등록된 앱에서 훑어보기 확장 프로그램을 찾습니다. 앱을 옮겼다면 새 위치에서 한 번 더 여세요.
