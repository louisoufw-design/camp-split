# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 這是什麼

露營分工（camp-split）：給朋友一起露營用的手機網頁。成員用 6 碼邀請碼加入露營團，認領公用裝備、整理自己的行李清單、記帳分帳。介面文字、程式註解和 commit 訊息都用繁體中文。

## 產品方向

- **目標使用者**：朋友和家庭都有，看每次出遊的成員而定。所以同一個團裡可能有長輩也有年輕人，介面要讓不常用 App 的人也看得懂。
- **下一個要做的功能**：營地天氣預報。在首頁顯示出發那幾天營地的天氣和降雨機率。
- **不做的事**
  - **不做金流**：分帳只記錄、算出誰該還誰多少，不串接 LINE Pay、轉帳等真正的付款。
  - **不加其他登入方式**：維持「名字＋密碼」，不加 Google、LINE 登入，也不加 email 驗證。
- **設計風格**：維持現在的風格，新功能照這套做。
  - 墨綠（`--pine`、`--pine2`）搭配帳篷橘（`--tent`、`--tentInk`），有戶外感。
  - 圓角卡片（`.panel`），按鈕高度至少 44px，方便手指點。
  - 支援深色模式：顏色優先用 `:root` 裡的 CSS 變數（多數用 `light-dark()` 同時定義淺色和深色），新寫的樣式不要寫死色碼。
  - 手機優先，底部分頁列要避開 iPhone 安全區域。

## 指令

這個專案沒有建置步驟、套件管理、lint 或測試。

- **本機執行**：`python -m http.server 8000`，再打開 http://localhost:8000 。直接用 `file://` 打開 `index.html` 大致也能用，但讀不到 `version.json`，版本檢查會失效。
- **檢查內嵌程式的語法**（唯一的自動檢查）：
  ```sh
  awk '/<script>/{f=1;next}/<\/script>/{f=0}f' index.html > /tmp/app.mjs && node --check /tmp/app.mjs
  ```
- **每次發佈前**（要 push 上線時），在 commit 之前用 Git Bash 執行 `./bump-version.sh`。只在本機試、還沒要發佈時不用跑。它用 `sed -i`，PowerShell 跑不了。它會用時間戳記當版本號，同時寫進 `index.html` 的 `APP_VERSION` 和 `version.json`，兩個檔案要一起 commit。已經開著的網頁每 3 分鐘和切回分頁時會讀 `version.json`，跟自己的 `APP_VERSION` 不同就顯示「有新版本」提示。沒跑這個腳本，使用者就不會被提醒重新載入。

## 架構

**前端只有一個檔案。** HTML、CSS、JS 全都在 `index.html`，supabase-js v2 從 CDN 以 UMD 全域變數載入。JS 用 `// ---------- 名稱 ----------` 分段（登入、個人資料/頭像、我的露營團、露營團內頁、首頁、我的行李、分帳、複製清單、新增/編輯物品、新版本提示、啟動）。CSS 分成好幾個 `<style>` 區塊，各自放在對應的 HTML 旁邊。

**畫面與狀態**
- 最上層有三個畫面：`#vAuth`（登入）、`#vHome`（露營團列表）、`#vTrip`（露營團內頁），用 `show(id)` 切換。
- `#vTrip` 裡的底部分頁列（`#secTabs`）用 `setSec()` 切換 `secHome`、`secGear`、`secBag`、`secMoney` 四個分頁。
- 狀態放在模組層級的 `let` 變數：`me`、`trip`、`items`、`members`（id → 顯示名稱）、`avatars`（id → 頭像網址）、`bag`、`expenses`、`eachDone`。
- 畫面用樣板字串重建 `innerHTML`：`render()` 畫公用裝備，`renderBag()` 畫我的行李，`renderMoney()` 畫分帳，`renderHome()` 畫露營團資訊和出發路線。使用者輸入的資料一律先經過 `esc()`。
- `av(id, name)` 產生成員頭像：有上傳照片就顯示照片，沒有就顯示名字第一個字配顏色的圓圈。
- 彈出視窗都是原生 `<dialog>`：`#dlg` 物品、`#dlgT` 露營團、`#dlgR` 出發路線、`#dlgX` 花費、`#dlgP` 個人資料、`#dlgC` 從之前的團複製清單。刪除類按鈕用 `dataset.sure` 做成要按兩次才執行。

**登入的特殊設計。** 使用者用「名字＋密碼」註冊，不是 email。`toEmail(name)` 把名字轉成十六進位，變成 `u<hex>@campsplit.app`，`fromEmail()` 可以轉回來。Supabase Auth 必須保持關閉 Email 驗證。登入名字和 `camp_profiles.name` 的顯示名稱是分開的：登入時用 `ignoreDuplicates` upsert 個人資料，才不會把改過的顯示名稱蓋回登入名字。

**即時同步。** `openTrip()` 會為每個露營團建立一個 channel，訂閱 `camp_items`、`camp_expenses`、`camp_each_done`、`camp_members`、`camp_trips` 的 `postgres_changes`，用 `later()` 做防抖。`leaveTrip()` 會移除 channel。

## 後端（Supabase）

- **專案**：project ref 是 `vuufcvirtchxizknnjhe`。publishable key 直接寫在 `index.html` 是刻意的，安全性靠 RLS。
- **共用專案**：同一個 Supabase 專案還有其他無關的表（`english_phrase_docs`、`fitness_*`）。這個 App 只能動 `camp_*` 開頭的表和 `camp-avatars` 儲存空間。
- **資料庫結構檔**：`supabase-setup.sql` 是資料庫變更的歷史紀錄，只往後加，用 `-- ===== vN：... =====` 分段。改資料庫時，要套用到線上專案（例如用 Supabase migration），**也要**把同樣的 SQL 補進這個檔案，加成新的 `vN` 段落。
- **資料表**
  - `camp_trips`：露營團，包含 `join_code`、`stops`（jsonb）和團主 `owner`。
  - `camp_members`：誰加入了哪個團。
  - `camp_items`：公用裝備。`mode` 是 `one`（一個人負責，`status` 依序為 open → claimed → bought → packed）或 `each`（每人各帶一份；`bringers uuid[]` 為 null 代表全員，包含之後才加入的人）。
  - `camp_each_done`：每個人「各帶一份」的品項是否完成。
  - `camp_personal`：個人行李清單。
  - `camp_expenses`：花費。包含付款人 `payer`、分攤的人 `split_among uuid[]`；還款記成 `kind='settle'`。
  - `camp_profiles`：顯示名稱 `name` 和頭像 `avatar_url`。
  - 刪除 `camp_trips` 時，其他相關的表會一起刪除。
- **RLS**：用 `security definer` 函式 `camp_is_member(trip_id)` 判斷是否為成員，避免權限規則互相遞迴。個人資料只有自己和同團的人看得到（`camp_shares_trip(user_id)`）。建團和加入走 RPC `camp_create_trip`、`camp_join`。只有團主能刪團。`camp_trips` 用欄位權限限制成員能改的欄位（`owner`、`join_code` 不能改），新增可編輯欄位時要補 `grant update (欄位)`。
- **頭像**：前端先把照片裁成正方形、縮成 256px，再存到公開的 `camp-avatars` 空間，路徑是 `<user id>/<時間戳記>.jpg`。儲存權限限制每個人只能寫入自己的資料夾。

## 安全規則

**鑰匙**
- 網頁裡只能用 anon／publishable key。絕對不能把 service_role 或 secret key、資料庫密碼寫進任何檔案，包括 SQL、文件、註解和 commit 訊息。
- 萬一寫進去並 push 了，只刪掉那一行沒有用，git 歷史裡還看得到：要立刻到 Supabase 後台撤銷、換新的。

**資料庫權限**
- 新增表格一定要在同一段 SQL 裡開 RLS，並寫好 policy。policy 一律指定 `to authenticated`，不開放給 `anon`。
- 任何人都能自己註冊，所以「已登入」不等於朋友。跟團有關的資料要用 `camp_is_member(trip_id)` 檢查，個人資料要用 `user_id = auth.uid()` 檢查；不要用 `using (true)`。
- 可以新增或修改的 policy 要寫 `with check`。RLS 只管哪幾列、不管哪些欄位，像 `owner` 這種不該被改的欄位，要另外用欄位權限或 trigger 擋。
- 隱藏按鈕不算權限控管，任何人都能拿公開的 key 直接呼叫 Supabase，限制一定要做在資料庫。
- `security definer` 函式會繞過 RLS：要設 `set search_path`、檢查 `auth.uid()`，並從 `public, anon` 收回執行權限。
- 新的 Storage 空間要限制檔案大小和類型，每個人只能寫自己的資料夾；public 空間不能放私密檔案。

**前端**
- 使用者輸入的文字放進 `innerHTML` 前要經過 `esc()`。網址放進 `href` 前還要確認是 `http://` 或 `https://` 開頭，因為 `esc()` 擋不住 `javascript:`。
- CDN 套件要固定完整版本號，不用 `@latest`。

**操作線上資料庫**
- 線上就是正式資料，沒有測試環境。修改結構、刪除或批次修改資料前要先問使用者。
- 改完結構後跑 Supabase Security Advisor 檢查。

## 工作慣例

- 使用者會先在 localhost 確認改動才發佈。發佈流程：`./bump-version.sh` → commit 改動的檔案 → push `main`。push 前要先問。
- commit 訊息用一行繁體中文，描述使用者看得到的改變。
