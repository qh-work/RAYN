# RAYN Weather

[English](README.md) · 简体中文 · [Mac mini 与 Apple TV 安装指南](docs/MAC_MINI.md) · [网页版](Web/README.md) · [安卓版](Android/README.md) · [Windows 桌面版](Windows/README.md) · [开发交接与源码入口](docs/HANDOFF.md)

RAYN 提供 Apple TV 原生天气应用、Windows 桌面组件、安卓安装包和适配桌面及手机的简体中文网页。一眼就能看到当前气温、接下来几小时的变化和近日温差。需要细节时，可以直接选中一小时、一天或一项读数。

[打开网页版](https://qh-work.github.io/RAYN/) · [备用网页](https://rayn-weather.majesticshortbread16.chatgpt.site) · [单文件 HTML](https://qh-work.github.io/RAYN/downloads/web-v1.0.6/RAYN.html) · [安卓 1.0.3](https://qh-work.github.io/RAYN/downloads/android-v1.0.3/RAYN-Android.apk) · [Windows x64](https://qh-work.github.io/RAYN/downloads/windows-v1.0.6/RAYN.exe)

**Apple TV 1.3.0 第 13 次构建为源码候选版。** [查看 tvOS 模拟器构建和测试记录](https://github.com/qh-work/RAYN/actions/workflows/ci.yml?query=branch%3Arelease%2F1.3-session-refactor)。遥控器交互、签名与实体电视仍待验收。暂未通过 App Store 或 TestFlight 分发。

![网页版上海夜雨实况。逐小时预报与地图并排，下方是十天温差、空气质量和四项读数](docs/media/web/shanghai.jpg)

上图为网页版读取真实天气服务后的截图。另有[纽约白天](docs/media/web/new-york.jpg)、[平板首页](docs/media/web/tablet.jpg)、[手机首页](docs/media/web/phone.jpg)、[逐小时曲线](docs/media/web/hours.jpg)、[单日详情](docs/media/web/day.jpg)、[空气质量](docs/media/web/air.jpg)和[天文页](docs/media/web/astronomy.jpg)。[历史 tvOS 图库](docs/media/README.md)保留了较早版本的模拟器和硬件记录。

## 穿衣指数与天气预警

| 设备 | 打开方式 |
| --- | --- |
| 网页、单文件 HTML 和安卓 | 点逐小时预报下方的「穿衣指数」或「天气预警」 |
| Windows | 在三种尺寸的组件上看穿衣简报或优先提醒。双击后点顶部两张卡片 |
| Apple TV | 选中首页实况查看详细穿衣建议。选中预警入口查看通报和风险时段 |

穿衣建议优先看体感温度，同时参考温差、风雨和紫外线。天气风险来自实况和未来 6 小时的预报。**中国大陆的近期官方通报只覆盖过去 24 小时的部分记录**，请按城市或区县选择地点并打开预警页。查不到记录或列表里有历史通报，都不能用来断定当前是否有预警。紧急情况请查看当地气象台最新发布。以上提醒在应用内展示。

## 可选的和风天气

[Windows 便携包](https://qh-work.github.io/RAYN/downloads/windows-v1.0.6/RAYN-Windows-x64-1.0.6.zip)和网页版默认沿用 Open-Meteo。持有个人和风 API 的用户可按 [Windows 配置说明](Windows/README.md)或[网页设置说明](Web/README.md)启用自己的预报服务。每次完整刷新消耗三个预报请求。未提供共享密钥。

## Windows 桌面组件

[Windows 版说明和构建步骤](Windows/README.md)适用于 Windows 10 和 11 的 x64 电脑。左键拖动组件，右键选择小、中、大三种尺寸，双击打开原生预报窗口。组件和窗口共用一个进程。关闭窗口后可继续使用组件，右键托盘图标可完全退出。

## 地点搜索与安卓安装

输入地名或大学名称，从结果中按城市、省州和国家选择。只查所选城市或区县的天气。学校所在城市来自在线目录，可能与具体校区不同。

[安卓版](Android/README.md)将界面和地名库装在手机里，支持安卓 8.0 及以上和 Chromium 108 或更新的系统 WebView。手机和网页版可在本地按省、市、区县逐级选择，也可用中文、拼音或区划代码搜索。Apple TV 也使用同一份地名库。实时预报需要联网。

## 在 Mac 上运行

### Apple TV

使用完整版 Xcode 27 及 tvOS 27 模拟器。在项目根目录执行下列命令，通过基础检查后会以公开的上海坐标打开模拟器，天气取自实时服务。

```sh
bash Scripts/verify-mac.command --run --city shanghai --scene current
```

日常使用时，首次进入可按地名搜索或主动打开设备定位。应用会保留旧版已保存的城市和偏好。模拟器无需签名。要安装到实体 Apple TV，请按[配对与签名步骤](docs/MAC_MINI.md)选择自己的开发团队。

### 网页

用浏览器打开[单文件版](https://qh-work.github.io/RAYN/downloads/web-v1.0.6/RAYN.html)，可通过“链接另存为”保存 `RAYN.html`。文件包含整个界面，实时数据需要联网。分享时只发这一个文件即可。

如需修改源码，请安装 Node.js 20 或更新版本。在项目根目录执行以下命令。

```sh
cd Web
npm start
```

打开 [本机网页](http://127.0.0.1:4173/)。首次显示上海的实时天气，可以切换城市或按需定位。使用方向键和回车浏览，Esc 返回。手机上可以横滑小时栏。单文件网页的构建方式和浏览器测试见[网页指南](Web/README.md)。

## 如何读这块屏幕

| 区域 | 信息和操作 |
| --- | --- |
| 顶栏 | 城市切换、当地日期和时间、雷达、天文与设置。 |
| 当前天气 | 城市、气温、天气和今日高低温。选中气温查看体感温度、穿衣建议、气压和能见度。 |
| 逐小时 | 将日出和日落插到真实时刻。小时读数能直接打开对应预报，标题优先显示生效的预警。 |
| 十天预报 | 同一把温标上比较每天的高低温，白点表示今天的当前气温。选中任意日期查看当天的逐时变化。没有小时数据时仅显示当日概况。 |
| 空气、风与湿度 | 查看欧洲 AQI、六种污染物趋势、风向、阵风和露点。各数据源分别显示时间和可用状态。 |
| 雷达与天文 | 回看历史降水回波，查看太阳轨迹、昼长和月相日历。附近海域有有效数据时显示海况。 |

电视默认手动浏览，首页提供六天预报，远距离模式显示五天。选中标题即可进入完整十天预报。设置里可以调整场景顺序、自动轮播、夜间亮度、保持唤醒和动态效果。tvOS 界面支持简体中文、繁体中文、英语、法语、德语、西班牙语、意大利语、日语和韩语。

首页地图使用本地地理数据。周边地名用于辨认方位，只有选中的城市显示气温。天空根据所选城市的太阳方位、云量、能见度及降水变化。月面采用 NASA 提供的月球表面可视化资料，明暗按所选时刻估算。天文页可以查看日照轨迹和十四天月相。

## 数据与限制

- 默认由 Open-Meteo 提供天气、城市检索、空气质量和海况。欧洲 AQI 采用 CAMS 模型，可能与本地监测站及中国 AQI 不同。
- 已识别的美国地点可查询 NWS 官方预警。美国本土雷达优先使用 NOAA，其他地区和必要的回退使用 RainViewer。缺少回波也可能是覆盖不足。
- 请求失败、无覆盖和缺测均有相应状态。网页可在标签页内暂存六个城市的预报，失败时保留原始时间，超过两小时改为显示上次记录。正式入口没有示例天气兜底。
- 可选 WeatherKit 需自行配置 Apple 开发者能力和署名。使用公开接口前请查看[数据与限制](docs/DATA_SOURCES.md)、[第三方条款](NOTICE.md)及[隐私政策](PRIVACY.md)。紧急情况、飞行和海上航行请查阅当地官方信息。

## 开发与验证

| 内容 | 入口 |
| --- | --- |
| 状态、服务和刷新规则 | [架构](docs/ARCHITECTURE.md) · [数据源](docs/DATA_SOURCES.md) |
| 图形、信息层级和遥控器 | [设计原则](docs/DESIGN_SYSTEM.md) · [硬件验收](docs/PHYSICAL_DEVICE_RELEASE_CHECKLIST.md) |
| 版本进度 | [本次变更记录](docs/CHANGE_RECORDS/2026-12-14-forecast-and-web.md) · [更新日志](CHANGELOG.md) · [后续计划](docs/ROADMAP.md) |
| 参与贡献 | [贡献指南](CONTRIBUTING.md) · [安全问题](SECURITY.md) · [项目来源](PROVENANCE.md) |

项目由 **QHWORK** 创建并维护。代码和原创资源使用 [MIT 许可证](LICENSE)。天气数据、地图、字体、月面图像与各平台服务另有授权条款。
