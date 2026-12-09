# LidAwake

macOS 選單列小工具：接著電源時，闔上筆電螢幕也不會睡著。

## 功能

- **接電源時闔蓋不睡**：有接電源、且「顯示器關閉時避免自動睡眠」已開啟時，用 `pmset disablesleep 1` 關掉睡眠。拔掉電源就恢復；若拔電源時蓋子是闔著的，會讓電腦馬上睡著。
- **用電池也不睡**：用電池時阻止閒置睡眠（闔蓋仍會睡），電量低於設定值（10–50%）自動停止。
- **闔蓋不睡時自動靜音**：闔蓋且不睡時自動靜音，打開蓋子後恢復原本的音量與靜音狀態。
- 選單中按「結束」會恢復闔蓋睡眠。

## 需求

- Apple Silicon Mac，macOS 14 以上
- Xcode Command Line Tools（`swiftc`）

## 安裝

```bash
./install-sudoers.sh   # 允許免密碼執行 pmset 的三個指令（需要管理員密碼）
./build.sh install     # 編譯、安裝到 ~/Applications，並設為登入時自動啟動
```

只編譯不安裝：`./build.sh`

## 移除

```bash
./uninstall.sh
```

會停止程式、恢復闔蓋睡眠，並刪除 App、LaunchAgent 與 sudoers 設定。
