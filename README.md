# Sileo描述汉化

Sileo描述汉化：Sileo 列表页直接汉化英文插件描述（thin arm64e / RootHide）

## 基本信息

- 包名：`com.tk.sileodesccn`
- 当前版本：`1.1-3`
- 架构：`iphoneos-arm64e`
- 依赖：`mobilesubstrate, firmware (>= 15.0)`
- 构建：GitHub Actions，Intel 免 brew（macos-15-intel）

## 详细说明

在 Sileo 列表页直接把英文插件描述翻译为简体中文，无需进入详情页。

## 兼容与打包口径

- Package：`com.tk.sileodesccn`；Name：Sileo描述汉化；架构：`iphoneos-arm64e` 单切片；压缩：xz。
- 依赖：`mobilesubstrate`、`firmware (>= 15.0)`。
- 注入目标（Filter Bundles）：`org.coolstar.SileoStore`、`org.coolstar.sileo`、`org.coolstar.SileoBeta`、`org.coolstar.SileoNightly`、`com.amywhile.sileo`。

## 工作方式

- **候选句识别**：列表文案先过保守判定，排除作者 / 版本行、纯标题、已译中文与无意义短词，只对真正的描述句发起翻译。
- **联网翻译 + 降级**：多翻译端点依次尝试；任一成功即采用，全部失败回调 nil 并保留原文，不崩、不改坏。
- **进程内缓存**：同一英文描述只请求一次，译文在进程内复用，减少重复联网。
- **字符集静态复用**：`setText:` 每帧触发，字符集在 `dispatch_once` 内建好，不反复创建。

## 工程结构

```
Sources/TKSileoDescCNTranslator.{h,m}   # 联网翻译管理器：缓存 + 多端点降级
Sources/TKSileoDescCNConfig.{h,m}       # 运行开关（当前默认启用，预留面板扩展）
Sources/TKSileoDescCNPaths.h             # 路径 / 端点常量
Sources/TKSileoDescCNPreferences.h       # 偏好读取占位
Hooks/TKSileoDescCNMain.xm               # 列表文案挂钩 + 候选句判定 + 译文回填
TKSileoDescCN.plist                      # MS 注入过滤
Makefile / TKSileoDescCNBuild.mk         # theos 工程
```

## 本地编译（需 macOS / Xcode 或完整 theos 工具链）

```bash
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide THEOS_PLATFORM_DEB_COMPRESSION_TYPE=xz
```
