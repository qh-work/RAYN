# RAYN 桌面天气 · Windows

这一版面向 Windows 10 22H2 和 Windows 11 的 x64 电脑。组件和预报窗口都由同一个 Win32 程序绘制，双击不会启动浏览器。直接[下载 RAYN.exe](https://qh-work.github.io/RAYN/downloads/windows-v1.0.6/RAYN.exe)，双击运行即可。1.0.6 版为 813.5 KiB，可[核对 SHA-256](https://qh-work.github.io/RAYN/downloads/windows-v1.0.6/SHA256SUMS)。已运行旧版时请先从托盘退出，换用新文件即可沿用设置。应用使用当前用户权限，无需安装服务、注册账户或另装运行库。

![同一份公开预报数据在三种桌面组件上的显示效果](Media/widgets.png)

## 和风天气可选接入

[下载 Windows 1.0.6 便携包](https://qh-work.github.io/RAYN/downloads/windows-v1.0.6/RAYN-Windows-x64-1.0.6.zip)。默认使用 Open-Meteo。若要使用和风天气，请准备自己的 [API Host](https://dev.qweather.com/docs/configuration/api-host/) 和 [API KEY](https://dev.qweather.com/docs/configuration/authentication/)。

1. 打开[和风控制台](https://console.qweather.com/)，创建项目和 API KEY，在设置中复制 API Host。
2. 在 Windows 搜索「编辑帐户的环境变量」，在用户变量中新建 `RAYN_QWEATHER_HOST`（小写主机名，以 `.qweatherapi.com` 结尾，无协议、端口及路径）和 `RAYN_QWEATHER_API_KEY`（个人 API KEY）。
3. 从托盘退出旧进程，重新启动。预报页底部会标注和风天气。删除两项变量并重启即可恢复默认来源。如未读到新变量，注销并重新登录后再启动。

仅在可信个人设备上配置。用户环境变量会持久保存，同一用户下的其他进程也可能读取。应用不会把凭据写入设置、地址或日志。每轮完整更新通过 HTTPS 请求和风实况、48 小时与 10 日预报，发送保留两位小数的地点坐标并消耗个人额度。遇到配置或调用错误会提示，不会自动更换预报源。其他数据来源保持不变。

## 桌面操作

首次启动会在主屏幕右上角显示上海的中号天气组件。可以直接右键选择「切换城市」。有普通窗口盖住组件时，在任务栏通知区域找到 RAYN 图标，右键可显示组件，双击可打开预报。

| 操作 | 结果 |
| --- | --- |
| 单击 | 保持原样 |
| 按住左键拖动 | 移动组件并记住位置 |
| 双击组件 | 打开原生天气预报，已经打开时切回同一个窗口 |
| 右键组件或托盘图标 | 选择尺寸、城市、温标、始终置顶、刷新、隐藏或退出 |
| 关闭预报窗口 | 回到桌面，组件保留 |
| 退出 RAYN | 关闭整个程序，停止联网 |

三种尺寸一次使用一种，切换时会保留所选城市，并尽量靠近原来的屏幕边缘。普通模式下其他窗口可以覆盖组件，也可以开启「始终置顶」。这是独立的可移动桌面窗，不需要 Windows 小组件面板，也不会修改壁纸或资源管理器。

| 尺寸 | 逻辑像素，不含阴影 | 信息 |
| --- | --- | --- |
| 小 | 168 × 168 | 城市、当前温度、天气状况、最高和最低温 |
| 中 | 356 × 168 | 增加六个时段。临近日出或日落时，会按时间顺序插入对应时刻 |
| 大 | 356 × 356 | 加上随后五天的预报、降水机会和温差条 |

## 穿衣指数与天气预警

三种尺寸都会显示简短的穿衣建议。有短时风险时优先显示黄色提醒。双击组件打开预报。

- 选择「穿衣指数」或按 `Ctrl + W`。按体感温度分五档，缺少体感时用气温。下方列出未来 6 小时的逐时温度和穿衣建议，连续时段穿法相同就合并显示。衣物建议还会考虑温差、风、雨雪和防晒。
- 选择「天气预警」或按 `Ctrl + J`。上方是根据天气数据推算的短时风险，下方显示官方来源。按左右键翻阅，使用鼠标滚轮或上下键滚动原文。`Esc` 返回预报。
- 选择国内目录中的城市、区县或街镇并打开预警页，程序才会按行政区核对中国气象局通报。仅收录过去 24 小时内的部分消息，含更新和解除。通报不一定仍在生效。国内通报使用北京时间，NWS 使用 UTC。请以当地气象部门最新发布为准。
- 对于明确识别的美国城市，组件或预报显示期间会检查 NWS 生效预警。设备定位只给出坐标，缺少行政归属时仍可看穿衣和短时风险。选择有名称的地点可核对相应官方来源。此应用不作系统推送。

![当天体感与未来六小时的分段穿衣建议](Media/clothing.png)

## 天气预报

- 按 `Ctrl + F` 或点「切换城市」。输入地名或大学名称，从结果中按城市、省州和国家选择。只查所选城市或区县的天气。学校所在城市来自在线目录，可能与具体校区不同。按上下键选中，回车确认。点击「联网搜索」或按 `Ctrl + Enter` 可以查找更多地区。
- 点小时栏的箭头、在小时栏滚动，或按左右键看另外 12 小时。点击日期可看气温曲线、降水、最大风速、最高紫外线和日出日落。点「返回实况」或按 `Esc` 返回。
- 按 `F5` 刷新。按 `Ctrl + 1`、`Ctrl + 2`、`Ctrl + 3` 切换组件尺寸。`Esc` 依次退出选择器、日期详情或预报窗口。
- 日常预报按所选城市的当地时间显示。空气质量采用欧洲 AQI，PM2.5 与 PM10 采用微克每立方米。数值为模型数据，可能与附近监测站或国内 AQI 不同。

![双击组件后打开的原生预报窗口](Media/forecast.png)

截图来自隔离的 Wine 10 测试环境，使用公开城市的实际预报。三种尺寸由测试程序调用和应用相同的绘制代码并排展示。已验证实际程序的拖动、双击、切换尺寸、换城、网络恢复和重复启动。Windows 真机的系统定位、屏幕缩放和资源占用仍需在真机确认。

## 联网与隐私

默认由设备直接向 Open-Meteo 通过 HTTPS 请求天气，正常情况下约 15 分钟刷新一次。打开预报时再请求空气质量。组件隐藏且预报关闭或最小化时，定时刷新暂停。用户主动刷新和正在进行的请求可能产生额外流量。网络失败会明确提示，之前成功获取的预报最多在内存中保留约两小时，退出即清除。应用没有内置账号、个人密钥、广告或统计服务。

- 全国通报目录由设备直接下载并在本机匹配。设备仅请求最多 8 份相关原文，目录和原文请求不附加搜索词或设备坐标。服务方能看到网络地址和通报编号。美国预警查询会向 NWS 提交所选城市的代表点。预警查询结果最多保留 10 分钟。
- 默认城市和手动选择的地点按城市或区县代表点查询。本地目录含 3,272 条记录，输入时在本机匹配。没有精确匹配时，输入后短暂停顿会自动联网。Open-Meteo 和 Wikidata 可能收到输入的内容。查询 ROR 时仅发送公开的条目编号。
- 点「使用当前位置」才向 Windows 请求一次位置。设备经纬度按照两位小数取整后查询天气和空气质量。位置在运行期间使用，不会写入设置文件，不会持续跟踪，也不会通过 IP 猜测地点。下次启动恢复手动城市。
- `%LOCALAPPDATA%\RAYN\weather.json` 保存上次手动选中的地点及其代表点、尺寸、屏幕位置、温标和置顶偏好。退出后可删除该文件重置设置。应用不会注册开机启动。
- 如果 Windows 未提供位置，可在「设置 → 隐私和安全性 → 位置」查看系统定位与桌面应用访问权限，或直接选择城市。未安装中文字体的系统可能需要补装简体中文字体。
- 此独立构建没有 Authenticode 发布者签名。Windows 可能显示未知发布者提示。请核实下载来源和 SHA-256 校验值。

## 数据与许可

- [Open-Meteo 天气预报](https://open-meteo.com/en/docs) 与 [使用条款](https://open-meteo.com/en/terms)。预报根据模型网格整理，显示时取整、翻译天气状况并计算时段与温差。公共接口面向符合条件的非商业使用，仍受服务商的访问限制约束。
- [空气质量](https://open-meteo.com/en/docs/air-quality-api) 由 Copernicus Atmosphere Monitoring Service（CAMS）通过 Open-Meteo 提供。
- 联网搜索使用 [Open-Meteo Geocoding](https://open-meteo.com/en/docs/geocoding-api) 与 [GeoNames](https://www.geonames.org/)，本地地名取自项目共用的 Wikidata 目录（CC0）。
- 天气数据采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)，GeoNames 采用 [CC BY 4.0](https://www.geonames.org/about.html)。本项目和第三方代码的许可见[内嵌声明](res/notices.txt)，数据来源和使用限制见[项目声明](../NOTICE.md)。
- 版式参考 Apple 的 [WidgetKit 演示](https://developer.apple.com/videos/play/wwdc2020/10028/?time=610) 与 [桌面组件示例](https://www.apple.com/newsroom/2023/09/macos-sonoma-is-available-today/)。图标和组件由本项目的代码绘制，应用图标沿用 RAYN 自有资源。

## 从源码构建

在 Linux 上安装 GNU Make、MinGW-w64 x86-64 Win32 线程模型的 GCC 14、原生 g++、Node.js 20 或更新版本及 nlohmann/json 3.11.3。请保留同级的 Web 目录，构建会从共用地名库生成只读索引。

```sh
cd Windows
mkdir -p out/include
cp -R /usr/include/nlohmann out/include/
make -j2
make test
```

构建产物为 `out/RAYN.exe`。可通过 `JSON_INCLUDE` 指定只含 nlohmann 目录的头文件路径。发布构建使用 LLVM LLD 19。系统能找到对应的 MinGW 链接器时，可在干净目录中使用 `make WINLINK=-fuse-ld=lld`。GNU ld 也可构建，文件大小可能不同。`make test` 校验数据模型、索引、穿衣、风险和 NWS。运行 `make out/paint-test.exe out/cma-test.exe` 可生成两个不联网的 Windows 测试，分别核对六种尺寸的重绘和 CAP 解析。`make out/network-test.exe` 会生成一个独立 Windows 测试程序，手动运行时通过 WinHTTP 查询公开的城市例子，检查天气、空气质量、地名、国内通报和美国预警服务。测试程序不读取设备位置。

`src/model.cpp` 和 `src/json.cpp` 处理天气数据、地名和偏好。`src/services.cpp` 与 `src/location.cpp` 使用 Windows 线程池、WinHTTP 和 WinRT。`src/app.cpp` 管理窗口、消息、托盘和刷新时机。`src/paint.cpp` 使用 GDI+ 和分层窗口。鼠标悬停只重画受影响的区域，关闭或最小化预报窗口会释放其画面缓存。
