# RAYN 天气 · Android

这是能直接安装的 APK，包名为 `com.qhwork.rayn`，版本 1.0.1（2）。最低 Android 8.0，系统 WebView 需要 Chromium 108 或更高版本。不包含原生动态库，同一个包可用于常见 ARM 和 x86 设备。

## 使用

已安装 1.0.0 的用户可直接覆盖安装，无需卸载。新版沿用原签名和包名，保留本机收藏和偏好。

1. [下载已签名的 RAYN-Android.apk](https://qh-work.github.io/RAYN/downloads/android-v1.0.1/RAYN-Android.apk)，用手机文件管理器打开并按系统提示安装。无需登录。可在 [GitHub 发布页](https://github.com/qh-work/RAYN/releases/tag/android-v1.0.1)查看版本说明或[核对 SHA-256](https://qh-work.github.io/RAYN/downloads/android-v1.0.1/SHA256SUMS)。
2. 点首页城市名或右下方的列表按钮，按省市浏览或输入城市、区县和拼音。点名称查看预报，点区县旁的箭头可继续选街镇。若希望下次仍显示这个地点，先点星标收藏，再点名称。
3. 允许定位是可选的。系统询问时可以拒绝，之后依然能手动选城。大致位置权限可在系统的应用权限设置中撤销。

界面、地图图形、月面图和国内地名库都在安装包中。实时天气、空气质量、海况、雷达和目录未收录的地名需要设备连接相关服务。若气象服务暂时无法访问，仍可查看地名列表、切换城市及管理收藏。应用不会用样张冒充实况。详见[隐私说明](../PRIVACY.md)和[数据来源](../NOTICE.md)。

## 天气查询和权限

每部手机直接向服务商发送请求。地名先在本地查找，未命中时才使用 Open-Meteo 的在线地名服务。手选城市只需联网，查询使用所选地点的参考坐标。主动选择“使用当前位置”才会申请大致位置。安装包不含账户令牌或付费接口密钥。

预报、海况和 CAMS 空气质量来自 [Open-Meteo](https://open-meteo.com/en/terms)，雷达视地点使用 NOAA 或 [RainViewer](https://www.rainviewer.com/api.html)。公开免费接口有非商业用途和调用频率限制，同一网络下的设备可能共享额度。实际可用性取决于设备网络及地区覆盖。商业分发前请核对各服务的许可。

## 构建

需要 JDK 17 或 21、Node.js 20+、Android SDK Platform 36、Android Build Tools 36.0.0、zip 和 unzip。将 `ANDROID_HOME` 指向本地 SDK，在仓库根目录执行以下命令。

```sh
npm --prefix Web ci
bash Android/build.sh
```

未提供签名信息时输出 `Android/out/RAYN-unsigned.apk`，仅用于检查。要生成自己的安装包，请使用你保管的 PKCS#12 密钥和仅本机可读的密码文件，放在仓库之外。密钥密码与密钥库密码需要相同。用同一签名和递增的 `versionCode` 才能覆盖安装后续版本。

```sh
export RAYN_KEYSTORE="$HOME/.rayn/release.p12"
export RAYN_KEY_ALIAS=rayn
export RAYN_STORE_PASS_FILE="$HOME/.rayn/release.pass"
export PATH="$ANDROID_HOME/build-tools/36.0.0:$PATH"
bash Android/build.sh
python3 Android/test/check-apk.py
```

可在不运行模拟器的情况下测试源地址、图片、天气服务、外链和脚本策略。

```sh
mkdir -p Android/out/tests
javac --release 8 -encoding UTF-8 -d Android/out/tests Android/src/com/qhwork/rayn/WeatherPolicy.java Android/test/WeatherPolicyTest.java
java -cp Android/out/tests com.qhwork.rayn.WeatherPolicyTest
```

`assets/index.html` 的内容来自实时版 [Web](../Web/README.md)。WebView 将应用内置的 HTTPS 地址直接映射到这个文件。顶层页面只加载内置内容，脚本用 SHA-256 校验。数据服务按主机和路径限定，用户主动点击的来源链接由系统浏览器打开。未启用文件访问、明文 HTTP、调试接口或 JavaScript 原生桥。设备返回手势按应用内历史逐层退出。
