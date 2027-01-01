<p align="center">
  <img src="docs/images/hero.jpg" alt="iPod Studio 的銀色和石墨黑機身，分別顯示音樂和相機選單" width="100%">
</p>

# iPod Studio

把閒置的 iPhone 變成一台用轉盤操作的隨身聽和相機。轉動外環翻閱 Spotify 歌單，按中央鍵選歌。切到相機後，同一個轉盤就能調整縮放、切換鏡頭和按下快門。

以 **iPhone 6s** 為設計起點，使用 SwiftUI、AVFoundation、PhotoKit 和 Spotify iOS SDK，部署目標為 **iOS 15**。相機可獨立使用。音樂由同一支手機上的 Spotify App 播放。

[操作方式](#操作方式) · [離線聆聽](#離線聆聽) · [編譯與安裝](#編譯與安裝) · [連接 Spotify](#連接-spotify)

## 操作方式

| 畫面 | 轉動外環 | 按中央鍵 | 其他按鍵 |
| :--- | :--- | :--- | :--- |
| 主選單 | 選取功能 | 進入 | MENU 返回，長按回主選單 |
| 音樂 | 瀏覽封面或快速捲動清單 | 開啟歌單或播放曲目 | 下鍵播放選取的歌單，左右鍵翻閱封面 |
| 正在播放 | 調音量 | 依序切換進度、隨機播放、評分和音量 | 下鍵播放或暫停，左右鍵切歌，長按快轉或倒轉 |
| 相機 | 縮放 | 拍照 | 左鍵切換前後鏡頭，右鍵啟動三秒倒數 |
| 相簿 | 選取縮圖或換張 | 查看照片或播放幻燈片 | 左右鍵換張，MENU 返回 |

- **選歌**　長按中央鍵在歌單封面與清單之間切換。進入歌單後，選取曲目後長按中央鍵可加入 Spotify 播放佇列或保留歌單。清單支援搜尋曲名和歌手。
- **播放**　按中央鍵切到進度模式，轉動外環，放開手指才跳到新位置。長按中央鍵可調整重複播放或查看來源歌單。評分儲存在本機。可用的控制項依 Spotify 連線狀態和音訊裝置而異。
- **拍照**　點預覽對焦，長按中央鍵切換格線。拍完點左下角縮圖回看，按 MENU 回到取景。照片存入系統「照片」App 的 **iPod-Sim** 相簿。首次使用時請允許相機和照片讀寫權限。
- **防誤觸**　將右上角開關向右滑，橘色表示已鎖定。向左滑即可解鎖。長按下鍵一秒進入待機，觸碰畫面喚醒。
- **外觀**　從「設定」切換銀色或石墨黑機身、轉盤震動及背光時間。預設閒置十秒後調暗，取景時維持亮度。

[銀色機身預覽](docs/images/silver.png) · [石墨黑機身預覽](docs/images/graphite.png)

## 離線聆聽

1. 連網時，在 Spotify 下載要聽的歌單。這項功能需要 Spotify Premium。
2. 在 iPod Studio 打開同一份歌單，選取一首曲目，長按中央鍵，選「保留這份歌單」。
3. 開啟飛航模式後，從「音樂 → 已保留的歌單」瀏覽曲目。若看到封面，先長按中央鍵切換到清單。斷線時按下鍵嘗試重新連線。

保留歌單只會儲存曲名、歌手和 Spotify 識別碼。Spotify SDK 無法列出裝置上的全部下載項目。歌曲能否離線播放取決於 Spotify 的下載狀態和授權。 [Spotify 離線聆聽](https://support.spotify.com/tw/article/listen-offline/) · [Spotify iOS SDK](https://developer.spotify.com/documentation/ios)

## 編譯與安裝

準備一台裝有 Xcode 的 Mac，以及一支可供開發簽署的 iPhone。請選用支援手機上 iOS 版本的 Xcode。 [Xcode 相容性表](https://developer.apple.com/xcode/system-requirements/)

在專案根目錄執行以下指令。安裝腳本會下載 Spotify iOS SDK **5.0.1**，驗證 SHA-256 後解壓縮到本機的 `Vendor/`。

```sh
bash Scripts/fetch-spotify-sdk.sh
open iPod-Studio.xcodeproj
```

1. 在 Xcode 選擇 **iPod-Studio** target，開啟 **Signing & Capabilities**。
2. 選擇自己的開發團隊，填入可用的 Bundle Identifier。
3. 選擇連接的 iPhone，按 **Run**。只使用相機時，安裝後即可開啟「相機」。

<details>
<summary>只驗證編譯</summary>

```sh
xcodebuild -project iPod-Studio.xcodeproj -scheme iPod-Studio \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath ./DerivedData CODE_SIGNING_ALLOWED=NO build
```

</details>

## 連接 Spotify

在 [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) 建立 App，啟用 iOS SDK 和 Web API，並填入以下資料。

| 欄位 | 設定 |
| :--- | :--- |
| iOS Bundle ID | 與 Xcode 的 Bundle Identifier 一致，專案預設為 `app.ipod-sim.studio` |
| Redirect URI | `ipod-studio-6s://spotify-callback` |

1. 在同一支 iPhone 安裝 Spotify 並登入。若使用開發模式，請確認帳號已獲准使用該 App。
2. 在 iPod Studio 選「設定 → Spotify」，貼上 Dashboard 的 **Client ID**。可選填歌單分享網址，方便直接開啟指定歌單。
3. 按「儲存」後選「授權 Spotify」，完成授權並返回 iPod Studio。第一次連線請保持網路暢通。

若授權失敗，請在「設定 → Spotify」核對 Bundle ID、Redirect URI 和診斷訊息。Spotify 對部分歌單的曲目讀取有限制，這時可選擇直接播放歌單。 [Spotify iOS 整合指南](https://developer.spotify.com/documentation/ios/getting-started)

## 專案狀態

已通過 iOS 15 目標的 Debug 與 Release 編譯，以及轉盤、選單和歌單資料的獨立測試。機身預覽由 macOS SwiftUI 渲染。iPhone 6s 上的音量控制、相機和離線播放仍待實機驗證。

靈感來自 [iPod classic 的 Click Wheel](https://cdsassets.apple.com/live/6GJYWVAV/user/ma1195_ipod_classic_160gb_user_guide.pdf) 和 [第五代 iPod nano 的相機](https://cdsassets.apple.com/live/6GJYWVAV/user/ma1194_ipod_nano_5th_gen_userguide.pdf)。這是獨立製作的個人專案。
