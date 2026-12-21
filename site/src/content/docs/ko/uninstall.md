---
title: "{app} 앱 제거하기"
description: 앱과 설정, 썸네일을 지우고 Finder를 기본 미리보기로 되돌립니다.
section: help
order: 3
---

## 앱 제거하기

1. {app} 앱을 열고 일반 섹션에서 **STL, OBJ 및 PLY 파일을 {app}로 미리보기**를 끕니다. Apple의 3D 미리보기가 돌아옵니다. 그렇지 않으면 macOS는 앱을 삭제한 뒤에도 그것을 꺼 둔 채로 둡니다.
2. {app} 앱이 열려 있으면 종료합니다.
3. {app} 앱을 **응용 프로그램**에서 휴지통으로 옮깁니다.
4. 터미널에서 훑어보기와 썸네일을 다시 불러옵니다.

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Finder를 다시 실행합니다. <kbd>⌥</kbd>를 누른 채 Dock의 Finder를 Control-클릭하고 **다시 실행**을 선택합니다.

Finder는 그 파일들에 대해 macOS의 기본 미리보기와 아이콘으로 돌아갑니다. Homebrew로 설치했다면 2단계와 3단계 대신 `brew uninstall --cask {tap}`을 실행하세요.

> [!WARNING]
> {app} 앱을 이미 삭제했는데 STL, OBJ, PLY 파일에 3D 미리보기가 나오지 않으면, 터미널에서 `pluginkit -e default -i com.apple.HydraQLPreviewExtension`을 실행해 Apple의 미리보기를 다시 켜세요.

## 설정 제거하기

설정은 앱 그룹 컨테이너에 있습니다. 설정도 지우려면 앱을 제거한 뒤 이 폴더를 휴지통으로 옮기세요.

```text
~/Library/Group Containers/{group}
```

Finder에서 **이동 › 폴더로 이동**(<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>)을 선택하고 경로를 붙여 넣은 다음 폴더를 휴지통으로 옮깁니다. Homebrew를 쓴다면 `brew uninstall --zap --cask {tap}`으로 앱을 설정과 캐시까지 함께 제거할 수 있습니다.

> [!TIP]
> {app} 앱을 제거하지 않고 잠시 쓰지 않으려면 시스템 설정 › 일반 › 로그인 항목 및 확장 프로그램 › 훑어보기에서 항목을 끄세요.
