# Changelog

## Unreleased
- 自動續簽失敗後會拉長重試間隔；裝置離線時先略過。
- 裝置不在附近時，選單會說明原因（上次續簽失敗時保留失敗原因）；剩不到 24 小時會發一次通知。
- 編輯 App 時若剛好完成續簽，按儲存不會再把到期日改回舊的。
- 把項目改指到另一個專案或裝置後，會重新開始並提示手動續簽一次，不再沿用舊的到期日；編譯工具卡住時會強制結束，不再擋住之後的續簽。
- 設定檔損壞或讀不出來時會先另存一份並告知，不再被空白設定覆蓋；前綴遺失時先暫停續簽，在設定精靈填回後恢復。無法存檔時會顯示提醒。
- 已開啟自動續簽但還沒續簽過、無法存檔或設定遺失時，選單列圖示也會顯示警告。
- 編譯無法啟動時，也會還原原本的描述檔。
- 紀錄檔超過約 5 MB 會自動輪替。
- App 圖示改為平面設計。

## 0.1.2
- 發佈用的 App 不再包含建置電腦上的路徑；打包前會自動檢查。

## 0.1.1
- 更新視窗改為繁體中文，並直接顯示更新內容。
- 新增指令安裝方式（README），可避開第一次打開時的「無法驗證開發者」提示。

## 0.1.0
- First release: menu-bar app that re-signs and wirelessly installs your own iOS apps before the free-account profile expires.
- Setup wizard, launch at login, automatic updates (Sparkle).
