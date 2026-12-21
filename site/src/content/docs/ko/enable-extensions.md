---
title: 확장 프로그램 켜기
description: 시스템 설정에서 macOS가 {app} 앱의 미리보기와 썸네일을 사용하도록 허용합니다.
section: start
order: 2
---

macOS는 앱의 훑어보기 확장 프로그램을 사용자가 켠 뒤에만 실행합니다. {app} 앱에는 파일 계열마다 하나의 미리보기 확장 프로그램과 썸네일용 확장 프로그램 몇 개가 있으므로, 원하는 것만 골라 켤 수 있습니다.

## 켜기

1. **시스템 설정**을 엽니다.
2. **일반**을 선택한 다음 **로그인 항목 및 확장 프로그램**을 선택합니다.
3. **확장 프로그램**까지 스크롤합니다. 목록이 앱별로 정렬되어 있으면 **카테고리별**을 선택합니다.
4. **훑어보기** 옆의 정보 버튼 <kbd>ⓘ</kbd>을 클릭합니다.
5. 원하는 {app} 항목을 켜고 **완료**를 클릭합니다.

{app} 앱의 **로그인 항목 및 확장 프로그램 열기** 버튼을 누르면 3단계로 바로 이동합니다.

이제 Finder에서 Markdown 메모나 3MF 프로젝트 같은 파일을 선택하고 <kbd>스페이스 바</kbd>를 눌러 보세요.

## 어떤 항목이 있나요

| 항목 | 미리보는 파일 |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, Jupyter 노트북, Mermaid |
| Code | 소스 코드, 설정 파일, 로그, diff, dotfile, `.env` 파일, JSON |
| Plain | 확장자 없는 파일과 다른 어떤 확장 프로그램도 맡지 않는 파일 |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV와 TSV, 속성 목록, 현지화 파일, SQLite, HAR |
| Archive와 Package | 압축 파일, 설치 프로그램, 디스크 이미지, 앱, 바이너리 |
| Media, Design, Ebook, Diagram | 같은 이름의 계열 |
| Folder | 폴더의 내용 |
| 썸네일 | 텍스트, 코드, Markdown, 3D 프린트 등의 Finder 아이콘 |

목록은 [버전](/docs/file-types/)마다 늘어납니다.

## 계열 끄기

같은 목록에서 해당 항목을 끕니다. Finder는 그 파일들에 대해 macOS의 기본 미리보기나 일반 아이콘으로 돌아갑니다. 앱 안의 [설정](/docs/settings/)에서도 계열을 끌 수 있습니다.

## 목록에 {app} 앱이 없을 때

- {app} 앱이 **응용 프로그램** 폴더에 있는지 확인하고 한 번 엽니다.
- 터미널을 열고 `qlmanage -r`을 실행한 다음 다시 확인합니다.
- 그래도 없나요? [문제 해결](/docs/troubleshooting/)을 참고하세요.
