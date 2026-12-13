# RAYN 天气网页版

这是简体中文网页，支持桌面、平板与手机。网页直接访问天气服务，无需注册账户或配置后端。首次打开使用上海的实时天气。点城市名可以搜索、收藏或主动请求设备定位。

## 在 Mac 上运行

需要 Node.js 20 或更新版本。保留整个仓库，以便测试读取共享的天文参考数据。

```sh
cd Web
npm start
```

打开 [本机网页](http://127.0.0.1:4173/)。开发服务器只监听本机，按 Control-C 停止。运行源码无需安装第三方库。设备定位需要浏览器许可及 HTTPS 或本机安全上下文。

## 浏览方式

- 宽屏首页可以直接选择气温、逐小时读数、日出日落、逐日预报、空气质量、风速和湿度。点小时区或十天区的标题进入完整预报。预警会优先占用小时区的标题位置。
- 手机上横向滑动逐小时预报，向下滚动查看更多信息。底部可切换主要页面。空气质量页支持切换六种污染物，图表数值随所选时刻更新。
- 电脑上用方向键或 Tab 移动焦点，回车确认，Esc 或浏览器后退键返回。设置可调整温度和计量单位、时间格式、动态效果、雨雪强度及雷暴微光。系统的减弱动态效果优先。
- 从 [纽约雷达](http://127.0.0.1:4173/?city=newyork#radar) 或 [上海空气质量](http://127.0.0.1:4173/?city=shanghai#air) 直接进入。城市参数只识别 `src/preferences.js` 中的内置 ID，地址栏不会写入设备坐标或城市搜索词。

## 生成单文件网页

```sh
npm ci --ignore-scripts
npm run build
```

输出为 `dist/RAYN.html`。脚本、样式、月面纹理和字体都在文件内。实时预报、城市搜索、雷达和地图仍需联网。部分浏览器会限制本地文件的联网、定位和存储权限，这时可用上面的本机服务器。

单独提供的 `RAYN-Preview.html` 用于离线评审。页面明确标注样张及数据时间，可切换六座城市并播放纽约的历史回波。它不会读取本机设置，也不会自动向外部服务发送请求。原始样张数据不随代码分发。维护者手头已有获准使用的样张时，可运行 `npm run build -- /path/to/samples.json`，该输入需包含规范化的 `cities` 和 `radar`。常规构建不加载任何样张。

## 检查改动

在 `Web/` 下运行 `npm test`。单元测试仅使用 Node 内置的测试框架。月相精度测试读取 [美国海军天文台的 2026 年主月相表](../Scripts/Fixtures/usno-phases-2026.json)。

可选的浏览器回归测试使用 Python 3.10+ 和 Playwright。运行前准备 Chromium 与 WebKit。测试会在本机拦截服务请求并提供固定输入，无需发送真实位置。

```sh
python3 -m venv ../.build/web-test
source ../.build/web-test/bin/activate
python3 -m pip install playwright
python3 -m playwright install chromium webkit
python3 test/browser.py
```

可用 `RAYN_BROWSERS=chromium` 只运行一个引擎，也可通过 `CHROMIUM_EXECUTABLE` 或 `WEBKIT_EXECUTABLE` 指定可执行文件。Linux WebKit 的结果不能代替 iPhone 或 Mac 上的 Safari 实测。

## 数据与隐私

常规页面只将显示偏好、主动收藏的城市及选中的收藏 ID 写入本地存储。当前标签页可在断网时找回最多六份近期城市预报，使用时检查两小时有效期。设备定位、预警和辅助数据不在这份城市缓存中。旧读数保留服务时间，失败和无覆盖分别显示。官方预警只支持识别为美国的地点，设备坐标缺少国家信息时需按名称选择美国城市。

数据服务有区域、授权与调用频次限制。对外部署前请阅读[数据来源](../docs/DATA_SOURCES.md)、[第三方声明](../NOTICE.md)和[隐私政策](../PRIVACY.md)。天气预报及雷达回放仅供参考，紧急情况应以当地主管部门信息为准。
