; Copyright (C) 2026 ResonChat contributors.
; SPDX-License-Identifier: AGPL-3.0-or-later

Unicode true
RequestExecutionLevel user
ManifestDPIAware true
SetCompressor /SOLID lzma
Name "ResonChat Portable"
OutFile "${OUTPUT_EXE}"
InstallDir "$PROFILE\ResonChat Portable"
BrandingText "ResonChat"

!include "MUI2.nsh"
!define MUI_ICON "..\..\assets\icons\app_icon.ico"
!define MUI_PAGE_HEADER_TEXT "$(ChooseFolder)"
!define MUI_PAGE_HEADER_SUBTEXT "$(FolderHint)"
!define MUI_DIRECTORYPAGE_TEXT_TOP "$(DataHint)"
!insertmacro MUI_PAGE_DIRECTORY
!define MUI_PAGE_HEADER_TEXT "$(Extracting)"
!define MUI_PAGE_HEADER_SUBTEXT "$(FolderHint)"
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_TITLE "$(Ready)"
!define MUI_FINISHPAGE_TEXT "$(DataHint)"
!define MUI_FINISHPAGE_RUN "$INSTDIR\resonchat.exe"
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "SimpChinese"

LangString ChooseFolder ${LANG_ENGLISH} "Choose a folder"
LangString ChooseFolder ${LANG_SIMPCHINESE} "选择解压目录"
LangString FolderHint ${LANG_ENGLISH} "Extract ResonChat without installing it."
LangString FolderHint ${LANG_SIMPCHINESE} "解压后即可运行 ResonChat，无需安装。"
LangString DataHint ${LANG_ENGLISH} "Run resonchat.exe from the extracted folder. Accounts and messages stay in the current Windows user's app data."
LangString DataHint ${LANG_SIMPCHINESE} "在解压目录中运行 resonchat.exe。账号和消息仍保存在当前 Windows 用户的应用数据目录中。"
LangString Extracting ${LANG_ENGLISH} "Extracting ResonChat"
LangString Extracting ${LANG_SIMPCHINESE} "正在解压 ResonChat"
LangString Ready ${LANG_ENGLISH} "ResonChat is ready"
LangString Ready ${LANG_SIMPCHINESE} "ResonChat 已解压"
LangString Extract ${LANG_ENGLISH} "Extract"
LangString Extract ${LANG_SIMPCHINESE} "解压"
InstallButtonText "$(Extract)"

Section
  SetOutPath "$INSTDIR"
  File /r /x *.pdb /x *.lib /x *.exp "${RELEASE_DIR}\*"
SectionEnd
