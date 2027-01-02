---
name: verify
description: 提交前、發版前或回報完成前，確認 KeepSigned 的改動真的能用：在沙盒裡跑單元測試、確認 App 建得起來，試著弄壞它，並說清楚哪些畫面與簽章流程沒驗證。只改文件時跳過。
---

# 驗證 KeepSigned

指令都在專案根目錄執行。任何一步失敗：找出原因、修好、從步驟 1 重來。不放寬測試，不重跑到過為止。

## 不能做

- 不啟動 App，也不跑 `xcodebuild test`：測試會寄生在真的 App 裡，一開就跳出設定精靈、要求通知權限、讀 Xcode 登入的帳號清單並尋找裝置。`KEEPSIGNED_HOME` 只換掉設定檔的位置，擋不住這些。
- 不讀、不列出、不使用憑證、描述檔、鑰匙圈；不跑 `security`、`devicectl`、真的重簽或安裝。
- 不跑 `scripts/release.sh`：它會讀鑰匙圈裡的更新金鑰。
- 不碰 `~/Library/Application Support/KeepSigned`。

## 每次提交前

### 1. 單元測試（平常約半分鐘；全新資料夾第一次約 2 分鐘，要連網下載 Sparkle）

```sh
.claude/skills/verify/unit-tests.sh
```

它把同一份原始碼組成暫存套件（放在不進 git 的 `build/verify-package`），每次重新建置，再於沙盒裡跑測試：擋網路、鑰匙圈、偏好設定與家目錄寫入。最後一行要是 `PASS`，且前一行的 `ran` 與 `expected` 數字相同。

有六項需要真的 App，會略過：`UpdateConfigTests` 四項（步驟 3 改查建好的 App）與 `BackoffTests` 裡兩項「設定檔遺失」的檢查。改到 `ResignService` 的這一段要明講沒驗到。新測試若會建立 `ResignService`，要一起加進腳本的略過清單：沙盒只是防呆，擋不住所有系統服務。

### 2. 補上這次改動的破壞測試

弄反前先把那個檔 `cp` 到暫存資料夾，還原時複製回來並用 `cmp` 確認相同；不用 `git checkout`、`restore`、`stash` 還原，會丟掉還沒提交的修改。

先確認測試裡有這次的情況，沒有就補一個。把改動暫時弄反，看到步驟 1 變成 `FAILED`，再還原並重跑步驟 1，要是 `PASS`。弄反後仍是 `PASS`，就是這次的改動沒被測到，要補測試：

| 改到 | 一定要有的情況 |
|---|---|
| `Validator`、交給指令列的值 | 開頭是 `-`、結尾多一個換行、`..` 路徑都要被拒絕 |
| `ConfigStore` | 檔案寫到一半、沒有讀取權限、存檔失敗：原檔要留著 |
| `ProfileCache` | 只搬完全相符的那一個；建置失敗要放回去。只用測試裡的假檔案 |
| 自動重簽、退避、通知 | 連續失敗、裝置離線、同一個錯誤出現兩次只通知一次 |
| `CommandRunner` | 工具逾時又不理會終止訊號 |

## 發版前

### 3. 正式設定建置（約 3 分鐘）

先完成上面的步驟。在暫存的 clone 裡做，不動使用者的 `KeepSigned.xcodeproj` 與 `build/`；clone 只含已提交的內容。需要 `xcodegen`。

```sh
T=$(mktemp -d) && git clone -q . "$T/repo" && (cd "$T/repo" && xcodegen generate --quiet && /usr/sbin/taskpolicy -c background nice -n 15 timeout 900 env -u SPARKLE_FEED_URL -u SPARKLE_PUBLIC_KEY xcodebuild build -quiet -packageAuthorizationProvider netrc -project KeepSigned.xcodeproj -scheme KeepSigned -configuration Release -derivedDataPath build CODE_SIGNING_ALLOWED=NO) && P="$T/repo/build/Build/Products/Release/KeepSigned.app/Contents/Info.plist" && plutil -extract SUFeedURL raw "$P" | grep -E '^https://github\.com/.+/appcast\.xml$' && test "$(plutil -extract SUPublicEDKey raw "$P" | base64 -d | wc -c | tr -d ' ')" = 32 && test "$(plutil -extract SURequireSignedFeed raw "$P")$(plutil -extract SUVerifyUpdateBeforeExtraction raw "$P")" = truetrue && plutil -extract CFBundleVersion raw "$P" | grep -Eq '^[0-9]+$' && echo "BUILD OK $T"
```

要印出更新網址，最後有 `BUILD OK`。這只證明建得起來、更新設定正確；沒有簽章，也不要打開它。

## 回報

- 寫明跑了哪些指令、`ran` 與 `expected` 的數字、弄反了哪裡與怎麼失敗。
- 這些沒有自動檢查，一律明講「未驗證」：選單、設定精靈、設定頁等所有畫面，通知，真的重簽與安裝到裝置，發佈簽章，自動更新。改到就請使用者在正式版確認。
