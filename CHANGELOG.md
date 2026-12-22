# Changelog

## Unreleased
- 自動續簽失敗後會拉長重試間隔；裝置離線時先略過。
- 設定檔損壞時會先另存一份，不再被空白設定覆蓋。
- 編譯無法啟動時，也會還原原本的描述檔。
- 紀錄檔超過約 5 MB 會自動輪替。

## 0.1.2
- 發佈用的 App 不再包含建置電腦上的路徑；打包前會自動檢查。

## 0.1.1
- 更新視窗改為繁體中文，並直接顯示更新內容。
- 新增指令安裝方式（README），可避開第一次打開時的「無法驗證開發者」提示。

## 0.1.0
- First release: menu-bar app that re-signs and wirelessly installs your own iOS apps before the free-account profile expires.
- Setup wizard, launch at login, automatic updates (Sparkle).
