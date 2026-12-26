# 阅读 Legado（iOS 重写版）

照安卓 Legado（阅读）的界面布局在 iOS 上用 SwiftUI 重写的阅读器。书源引擎与阅读器复用自书阁项目（按起点/番茄 qimo 书源调过），未复制 Legado 安卓源码。

## 功能（第一版）

- 底部四 tab：书架 / 发现 / 订阅 / 我的
- 书架：列表样式（封面 + 书名 +最新章节 + 未读徽标）、排序、刷新全部目录、长按删除
- 发现：已启用书源的发现分类 → 书单翻页
- 搜索：跨已启用书源搜索
- 书源管理：文件 / 粘贴 / 链接导入、启用禁用、删除、登录信息填写、网页登录
- 书籍详情、目录、正文阅读（段评气泡、章评、作者说、听书、阅读设置，复用书阁阅读器）
- 阅读进度、阅读时长统计、阅读记录
- 订阅（RSS）：第一版为占位，后续补

## 编译出 IPA（GitHub 云端，无需 Mac）

### 第一步：建仓库

在 GitHub 新建公开仓库，建议名 `legado-ios`（不要勾选初始化 README）。

### 第二步：加编译配置

在仓库里新建文件 `.github/workflows/build-ipa.yml`，把下面整段粘贴进去提交：

```yaml
name: Build IPA

on:
  push:
    branches: [main]
  workflow_dispatch:

permissions:
  contents: write

jobs:
  build:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4

      - name: Build unsigned app
        run: |
          xcodebuild \
            -project Legado.xcodeproj \
            -scheme Legado \
            -configuration Release \
            -sdk iphoneos \
            -derivedDataPath build \
            CODE_SIGNING_ALLOWED=NO \
            CODE_SIGNING_REQUIRED=NO \
            CODE_SIGN_IDENTITY="" \
            build

      - name: Package IPA
        run: |
          mkdir -p Payload
          cp -R build/Build/Products/Release-iphoneos/Legado.app Payload/
          zip -r Legado-unsigned.ipa Payload

      - name: Publish release
        uses: softprops/action-gh-release@v2
        with:
          tag_name: ipa-latest
          name: Legado IPA (latest)
          files: Legado-unsigned.ipa
```

### 第三步：推代码

把本项目全部文件（`Legado/`、`Legado.xcodeproj/`、`README.md`、`.gitignore`）推到仓库 `main` 分支。推上去后 Actions 会自动编译，完成后在仓库 Releases 的 `ipa-latest` 里下载 `Legado-unsigned.ipa`，用 AltStore / 爱思签名安装（免费 Apple ID 签名有效期 7 天）。

注意：带 Token 的书源文件不要推到公开仓库，在 App 里导入即可，Token 只留在手机上。

## 说明

- Bundle ID：`com.buzeti.legado`，显示名「阅读 Legado」，最低 iOS 16。
- 本项目在 Linux 上编写并做静态检查，未经本地编译验证；首次云端编译如有报错，把 Actions 日志发回来修。

<!-- build retry 2026-12-26 -->

<!-- rebuild trigger 2026-12-26 -->

<!-- retrigger build 2026-12-26 -->
<!-- retrigger 2 -->
