# 在 Mac mini 上验证 RAYN Weather

[查看 tvOS 模拟器构建和测试记录](https://github.com/qh-work/RAYN/actions/workflows/ci.yml?query=branch%3Arelease%2F1.3-session-refactor)。本地仍需检查遥控器交互、签名与实体 Apple TV。先用模拟器检查界面和遥控器焦点，再把同一份工程装到电视上。模拟器无需签名，脚本不会上传日志、截图或代码。

## 准备

1. 将[Apple TV 源码分支](https://github.com/qh-work/RAYN/tree/release/1.3-session-refactor)下载到 Mac 本地，保留同一级的 `RAYN.xcodeproj`、`RAYN`、`Scripts`、`RAYNTests`、`RAYNUITests` 和 `Web`。
2. 安装并打开完整版 Xcode 27 或更高版本，完成首次初始化。在 Xcode 的 **Settings → Components** 确认已安装 tvOS SDK 和 tvOS 27 模拟器运行时。在 **Settings → Locations** 选择这套 Xcode 的命令行工具。可参考 [Apple 的组件安装说明](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components)。
3. Mac 的系统版本需要支持所用 Xcode。核心检查以 macOS 26 为最低运行目标，另需命令行 Ruby 2.6 或更高版本及其标准 JSON 库。

## 一次运行项目检查

在 Finder 中双击 `Scripts/verify-mac.command`。也可以在项目根目录打开终端执行下列命令。

~~~bash
bash Scripts/verify-mac.command
~~~

脚本会依次检查项目文件、资源、版本、多语言词条和核心逻辑，使用 tvOS 真机 SDK 检查类型，在 Apple TV 4K 模拟器上构建 Debug 应用并执行 `RAYNTests`。默认不安排公开服务联网检查、UI 测试和截图。

- 优先复用现有的 tvOS 27 Apple TV 4K 模拟器。找不到兼容设备时会创建临时设备，在检查结束或失败时仅删除自己创建的设备。
- 本次结果保存在 `.build/verify-mac.XXXXXX/`。终端会显示实际目录。在 Finder 打开项目，按 **⇧⌘.** 显示隐藏目录，双击 `Unit.xcresult` 或 `UI.xcresult` 用 Xcode 查看结果。脚本若无法读取任一测试摘要，会停止并提示检查对应的结果包。若有失败，从同目录对应步骤的 `.log` 中查找第一条 `error:`。
- 脚本通过 `xcresulttool` 显示通过、失败和跳过的用例数。没有实际通过的用例时检查失败。UI 测试只要有跳过也会报错。可在 Xcode 打开对应结果包查看。
- 编译缓存位于 `.build/DerivedData-mac/`。请同一时间只跑一份脚本。
- 日志和测试结果可能包含本机路径、模拟器标识及签名信息。分享前只摘取与错误有关的几行并隐去个人信息。

## 体验新界面

以下命令按需使用，都会先完成基础检查。启动和截图使用 Debug 的公开城市坐标，天气仍来自实时服务。这个模式不会读取或改写原有收藏和偏好。

~~~bash
bash Scripts/verify-mac.command --release
bash Scripts/verify-mac.command --run --city shanghai --scene current
bash Scripts/verify-mac.command --run --city beijing --scene astronomy
bash Scripts/verify-mac.command --screenshot --city new-york --scene airQuality --wait 20
bash Scripts/verify-mac.command --ui
bash Scripts/verify-mac.command --live
~~~

| 参数 | 效果 |
| --- | --- |
| `--release` | 用 tvOS 实体设备 SDK 编译完整 Release 应用，不签名、不安装。无需配对 Apple TV。 |
| `--run` | 安装并打开模拟器上的 Debug 应用。如未显示画面，在 Device Hub 侧边栏选择已启动的 Apple TV 4K。若使用临时设备，终端会等你按回车再清理。 |
| `--city` | 支持 `shanghai`、`beijing`、`shenzhen`、`new-york`、`london`、`vancouver`。默认上海。 |
| `--scene` | 支持 `current`、`hourly`、`daily`、`radar`、`airQuality`、`astronomy`。默认首页。 |
| `--screenshot` | 为本次截图单独创建干净的模拟器，保存 PNG 后清理它。默认等待 15 秒，`--wait` 可设为 1 至 180 秒。 |
| `--ui` | 离线运行 36 项遥控器测试，覆盖九种语言的远距布局、12/24 小时制、控件重叠、单日逐小时图、长预警、服务失败和返回焦点。 |
| `--live` | 用公开地点检查服务响应。服务覆盖、网络和限流可能影响结果。 |

只有 Debug 版 UI 测试主动请求时才使用合成数据，预报页面标有 **UI TEST**。自动化测试不访问定位或天气服务，雷达只使用测试时间轴。Release 不包含这些测试数据。手动运行和截图仍请求实时天气，分享前请核对城市、日期和加载状态。

首页右侧地图使用随应用附带的地理数据，只有所选城市标注气温。按下地图会打开降水雷达。模拟器默认不显示实时雷达图块，请在真机检查回放。

## 单独核对地图归档

普通安装不用重新制作地图。模拟器中的 `WeatherAtlasTests` 会从应用资源读取地图，检查各图层、多语言地名、日期变更线、两极和异常数据。检查源码包或准备发布时，可在项目根目录用 Python 3 离线核对 tvOS 与网页两份地图，并记录输出的字节数和 SHA-256。

~~~bash
python3 Scripts/Atlas/generate.py --check
~~~

保留 `--check`，省略它会重新生成文件。若检查失败，先确认两个版本来自同一提交，再按[地图制作说明](../Scripts/Atlas/README.md)排查。装有 Node.js 20 或更高版本时，可另跑 `node --test Web/test/atlas.test.js` 检查索引、标签和坐标。

## 配对并安装到实体 Apple TV

1. 让 Mac mini 和 Apple TV 接入同一个启用 IPv6 的局域网，允许设备互相发现。Apple TV 打开 **设置 → 遥控器与设备 → 遥控器 App 与设备**，停留在配对页面。
2. Mac 上选择 **Xcode → Open Developer Tool → Device Hub**。点击 **＋ → Pair Nearby Device…**，选择 Apple TV，点击 **Next**，在 Mac 输入电视显示的配对码。配对后 tvOS 自动显示开发者设置，无需单独启用 Developer Mode。详见 Apple 的[设备配对指南](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)和 [tvOS 开发者设置说明](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)。
3. 在 **Xcode → Settings → Apple Accounts** 登录自己的 Apple 账户。打开 `RAYN.xcodeproj`，选择 **RAYN** 应用目标和 **Signing & Capabilities**。启用自动签名，选择开发团队。若既有 Bundle ID 不属于该团队，可在本地副本改用自己的唯一标识。签名设置和描述文件仅保留在本机。
4. 使用默认的 Open-Meteo 配置无需启用 WeatherKit。选择 **RAYN** 方案和已配对的实体设备作为运行目标，按 **⌘R**。设备系统需满足工程的 tvOS 27.0 最低部署版本。实体设备使用 Xcode 签名，不要套用模拟器命令里的禁用签名参数。
5. 若只想用公开地点检查真机画面，可在 **Product → Scheme → Edit Scheme → Run → Arguments** 的环境变量中临时设置 `RAYN_CAPTURE_LOCATION=shanghai`，配置选 Debug。验收真实定位前关掉这个变量。不要提交个人方案设置。

## 在沙发位置检查

首页默认焦点在左上角切城按钮。向下依次到中央气温、逐小时标题和小时格。标题向右到地图，从“现在”向下到左下方的逐日预报。右下四张卡依次为紫外线、日照、风和湿度。单击打开，按返回逐层退出。

下表适用于数据完整时的首页。“现在”和日出日落事件各占一格。点逐日标题仍可查看完整十天。

| 观看距离 | 24 小时制 | 12 小时制 | 逐日预览 |
| --- | ---: | ---: | ---: |
| 近 | 12 格 | 10 格 | 6 天 |
| 标准 | 11 格 | 10 格 | 6 天 |
| 远 | 9 格 | 8 格 | 5 天 |

| 场景 | 观察要点 |
| --- | --- |
| 首次选城 | 未选择城市时拒绝定位，检查提示与搜索焦点。重新到系统设置授权，回到应用后应能重新定位。已有收藏时也要检查是否能正常显示和刷新。 |
| 晴天与夜间 | 从常用位置读出城市、气温、高低温和下一小时。检查暗部月面、日照曲线和底部更新时间。 |
| 小时与十天预报 | 选中某小时后检查时刻一致。当日的日出日落进入天文，次日事件打开对应日期详情。切换日期后返回，焦点应跟随所看日期，超出首页预览时落在预览末行。 |
| 单日逐小时图 | 打开明天的详情，再看这一天的小时图。初始焦点应靠近当地正午，左右移动时读数随时刻变化，日期不变。按两次返回，依次回到详情里的入口和原日期行。隐藏逐小时页面后，详情不再显示该入口。 |
| 雷达与空气质量 | 慢网时，雷达画面与时刻一致。缺测时能看懂数据不可用。空气质量在色带之外有等级文字，逐小时数值与时间对齐。 |
| 日月与天气效果 | 打开日照和月相详情，切换日期。观察日出日落、月升月落缺值时的短横线。打开减少动态效果后，检查运动是否停止或减弱。开启调暗闪烁灯光后，雷暴不应闪光。 |
| 故障及恢复 | 首次拒绝定位后可手动搜城市。试一次快速切城、断开网络再恢复、回到系统桌面再进应用，确认不会出现上个城市的数据。 |
| 电视与投影 | 先按日常画面模式查看，再测 1080p、4K 和三档观看距离。检查安全区四边、长地名、负温、焦点框。再试增加对比度、降低透明度及旁白。 |

正式发布前还应按 [实机发布检查表](PHYSICAL_DEVICE_RELEASE_CHECKLIST.md) 测试性能、隐私和来源。脚本成功只代表所选检查通过，无法代替实体电视验收。

## 常见阻塞

- **系统选中了命令行工具版本的 Xcode**。可单次指定开发目录，再运行验证，不改变全局配置。

  ~~~bash
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash Scripts/verify-mac.command
  ~~~

- **Finder 未执行脚本**。先核对源码来自可信仓库，在终端用上面的 `bash` 命令运行，无需关闭 Gatekeeper。
- **缺少运行时或无法创建设备**。在 **Settings → Components** 安装 tvOS 27 运行时，在 **Device Hub → ＋ → Simulators** 中手动创建一台 Apple TV 4K，再重跑。
- **真实设备未出现**。检查电视配对页面、本机局域网权限、路由器的客户端隔离和 Xcode 支持的设备系统版本。配对码和 Apple 账户密码只在本机或电视的系统界面输入。
