# RAYN 开发交接

2026 年 12 月 20 日更新 · [项目说明](../README.zh-CN.md) · [数据来源](DATA_SOURCES.md) · [安装指南](INSTALLATION.md)

**接手时先选对分支。** 网页、手机、Windows 和 Apple TV 的共同起点是 [`f172b4c`](https://github.com/qh-work/RAYN/commit/f172b4c569fc73b1b46e4e08f95a2a4e560e5786)。投影仪的遥控器与桌面联动在 Vidda 分支，另有独立的轻桌面工程。继续开发时先核对目标分支的最新提交，下面的版本号用于复现本次检查。

## Windows 1.0.6 与单文件网页

两端默认使用 Open-Meteo，用户可选择使用自己的和风 API Host 与 API KEY。参见 [Windows 说明](../Windows/README.md) 和 [网页说明](../Web/README.md)。Windows 入口为 `Windows/src/services.cpp`、`qweather_options.hpp` 和 `qweather.cpp`。网页从 `Web/src/qweather.js`、`weather.js` 与 `session.js` 开始。只用合成数据写公开测试，禁止将个人凭据或已配置的成品提交。缺失预报应保留时间空位，不可用实况冒充。

## 去哪里改

| 目标 | 仓库与分支 | 从这些文件开始 |
| --- | --- | --- |
| 网页、单文件 HTML、安卓手机版 | [qh-work/RAYN · release/1.3-session-refactor](https://github.com/qh-work/RAYN/tree/release/1.3-session-refactor) | [页面入口](../Web/src/app.js)、[天气请求和缓存](../Web/src/session.js)、[地点联想](../Web/src/related-places.js)、[Android 容器](../Android/src/com/qhwork/rayn/MainActivity.java) |
| Windows 原生组件与预报窗口 | [qh-work/RAYN · windows/native-widgets](https://github.com/qh-work/RAYN/tree/windows/native-widgets) | [窗口与操作](../Windows/src/app.cpp)、[绘制](../Windows/src/paint.cpp)、[数据请求](../Windows/src/services.cpp) |
| Apple TV 原生应用 | [qh-work/RAYN · release/1.3-session-refactor](https://github.com/qh-work/RAYN/tree/release/1.3-session-refactor) | [天气状态](../RAYN/App/WeatherSession.swift)、[地点搜索](../RAYN/Services/OpenMeteoLocationSearchProvider.swift)、[遥控器焦点](../RAYN/App/BroadcastNavigator.swift) |
| Vidda 上的 RAYN | [markyue/RAYN · vidda/community](https://github.com/markyue/RAYN/tree/vidda/community) | [选城与启动](https://github.com/markyue/RAYN/blob/vidda/community/Web/src/app.js)、[偏好与收藏](https://github.com/markyue/RAYN/blob/vidda/community/Web/src/preferences.js)、[方向键](https://github.com/markyue/RAYN/blob/vidda/community/Web/src/navigation.js)、[地点共享](https://github.com/markyue/RAYN/blob/vidda/community/Android/src/com/qhwork/rayn/PlaceProvider.java) |
| Vidda 主页天气组件 | [markyue/vidda-projector-guide · main](https://github.com/markyue/vidda-projector-guide) | [读取默认城市](https://github.com/markyue/vidda-projector-guide/blob/main/home/src/main/java/tv/c3s/guide/home/SkyClient.java)、[请求预报](https://github.com/markyue/vidda-projector-guide/blob/main/weather/src/main/java/tv/c3s/guide/weather/WeatherService.java) |

改网页时从 `Web/src` 与 `Web/styles` 入手。单文件由 `npm --prefix Web run build` 生成。安卓沿用这套页面，由 `bash Android/build.sh` 重新打包。修改后的页面需要分别发布到网站和 APK。网页发布分支为 `gh-pages`。

## 已确认的行为

- **查天气的单位是具体地点。** 先查本地地名，必要时由 Open-Meteo、Wikidata 和 ROR 补充候选。州省用于区分同名地点，学校名称用于帮助用户找到所在城市。保留用户选择这一步，收藏只保存地点。候选服务暂时不可用时保留已查到的城市。
- **桌面和应用各有一个城市。** Vidda 版支持把甲城设为桌面默认，临时查看乙城。重新打开应用仍看乙城，桌面保留甲城。组件读取城市名及取整到 0.1 度的坐标，再独立向 Open-Meteo 请求预报。排查两处读数差异时先核对地点、坐标精度、更新时间与单位。
- **穿衣建议、预报风险、官方预警各有来源。** 穿衣建议和近期风险由天气数据计算。官方通报存在时效和覆盖限制，未查到通报时保留这一说明。更换服务商时同步更新来源、单位、时区、隐私与缺失值处理。

## 下一轮优先处理

以下是 Vidda 分支 [`3c88c47`](https://github.com/markyue/RAYN/commit/3c88c472eab4cb80188bb4987656b2d96b000ca7) 的待办。用发行 APK 内置页面、模拟天气和模拟定位复查了前两项的页面行为。跨应用同步依据源码分析，仍需在设备上验收。

| 优先级 | 复现方式与问题 | 完成标准 |
| --- | --- | --- |
| 1 | 全新启动会先请求预设地点。只点另一地点的“设为默认”，重启可能仍显示预设地点。 | 首次选城前不发起地点预报请求。首次设为默认后直接显示该城，重启结果一致。 |
| 2 | 首次用“当前位置”时，设备坐标可能进入桌面共享字段。取消收藏会清空默认值，桌面可能还留着旧记录。 | 定位只供本次查看。默认城市与收藏独立，清除默认值时同步清空桌面旧值。隐私说明与实际保存行为一致。 |
| 3 | 安卓前台每秒读取页面。桌面冷启动只比较缓存中的城市名称，同名地点可能沿用旧天气。 | 在初始化和默认地点变化时同步，离开应用时核对一次。缓存同时校验地点标识或坐标。 |
| 4 | 遥控器滚动次数减少后，首次整页绘制仍可能耗时较长。 | 先显示有效实况和更新时间，再局部更新补充卡片。用同一设备、同一按键路径比较首个有效气温和焦点响应耗时，单独记录首次滚动。 |

## 发布前核对

- 公开手机版为 1.0.3。投影仪 [套件 v1.3.6](https://github.com/markyue/vidda-projector-guide/releases/tag/v1.3.6) 附带的 `C3S-Rayn-1.3.5.apk` 内部版本为 1.0.4（5）。该包的 WebView 客户端标识仍为 1.0.3，下次发版需同步 [WeatherPolicy.java](https://github.com/markyue/RAYN/blob/vidda/community/Android/src/com/qhwork/rayn/WeatherPolicy.java) 与应用清单。
- 两个 APK 包名相同，签名证书不同，无法直接互相覆盖安装。分别沿各自的签名链验证升级，保留用户原有数据。投影版还需验证同签名桌面能读到正确城市。
- 检查网页、APK、桌面组件三处时分别记录代码提交、应用版本与套件版本。[发行清单](https://github.com/markyue/vidda-projector-guide/blob/v1.3.6/release/1.3.6/manifest.json) 可用于核对已下载的包。签名材料、服务密钥和个人位置留在公开仓库之外。
