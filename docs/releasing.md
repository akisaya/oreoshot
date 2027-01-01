# 打包和发布 OreoShot

[macOS 工作流](../.github/workflows/macos.yml) 在 GitHub 托管的 Mac 上运行回归测试，仅为 Apple 芯片（`arm64`）打包。打包完成后会重新解压 ZIP，验证架构、签名和应用标识。

| 触发方式 | 结果 |
| --- | --- |
| 推送到 `main` | 只运行回归测试 |
| 向 `main` 提交拉取请求 | 运行回归测试、打包检查和一次性证书试签 |
| 在 Actions 里选择 Run workflow | 运行回归测试、打包检查和试签，在 Artifacts 下保留测试 ZIP 14 天 |
| 推送与应用版本对应的标签，如 `v1.3.18` | 测试、打包和签名校验通过后，自动发布 GitHub Release，附带 arm64 ZIP 和 SHA-256 校验文件，随后更新产品主页 |

推送到 `main` 或向其提交拉取请求时，如果改动仅涉及 Markdown 文件、`docs/`、`site/`、`Scripts/build-pages.py` 或 `.github/workflows/pages.yml`，GitHub 会跳过 macOS 工作流。混合提交仍按上表执行。版本标签和手动运行不受路径过滤影响。

下载 [Actions 测试包](https://github.com/akisaya/oreoshot/actions/workflows/macos.yml) 需要登录 GitHub。面向普通用户分发时，请使用已公开的 [Releases](https://github.com/akisaya/oreoshot/releases)。

## 发布产品主页

[产品主页](https://akisaya.github.io/oreoshot/) 的模板和静态文件放在 [`site/`](../site/)，使用指南和维护文档放在 `docs/`。

仓库的 **Settings → Pages → Source** 选择 **GitHub Actions**。标签发版成功或直接在 GitHub 发布正式版后，`refresh-pages` 会在 `main` 上触发 [Pages 工作流](../.github/workflows/pages.yml)。修改 `main` 上的 `site/`、[构建脚本](../Scripts/build-pages.py) 或 Pages 工作流也会重新部署。

OreoShot 的[独立站点地图](https://akisaya.github.io/oreoshot/sitemap.xml) 随官网一起部署。新增需要收录的独立页面时，将其完整规范网址加入 [`site/sitemap.xml`](../site/sitemap.xml)。仅更新版本号和下载链接时无需修改站点地图。

Pages 读取最新正式版，校验版本号、arm64 ZIP 的文件名、上传状态、大小和下载地址，再替换 [首页模板](../site/index.html) 中的占位符。每种占位符至少保留一处，可以重复使用，标签、属性顺序和按钮数量均可调整。

| 占位符 | 发布时的内容 |
| --- | --- |
| `{{DOWNLOAD_URL}}` | 已校验的 arm64 ZIP 下载直链 |
| `{{RELEASE_URL}}` | 对应版本的 GitHub Release 页面地址 |
| `{{VERSION}}` | 带 `v` 前缀的版本号 |

直接在 GitHub 发版时，请先上传 ZIP 再发布。若版本号或安装包校验失败，官网保留上次成功部署的内容。修复后可在 [Pages 运行记录](https://github.com/akisaya/oreoshot/actions/workflows/pages.yml) 选择 **Run workflow**，从 `main` 重新部署。

在仓库根目录运行以下命令即可[本地预览](http://127.0.0.1:8000/)。`--preview` 无需访问 GitHub，版本显示为「最新版」，下载按钮指向最新发布页。修改模板后重新生成预览即可。

```sh
mkdir -p .build/site-preview
cp -R site/. .build/site-preview/
python3 Scripts/build-pages.py --preview > .build/site-preview/index.html
python3 -m http.server 8000 --bind 127.0.0.1 --directory .build/site-preview
```

## 发布一个版本

1. 在 [Info.plist](../Resources/Info.plist) 中更新版本号和构建号，将修改合入 `main`，确认回归测试通过。如需在打标签前验证安装包，在 Actions 中手动运行 macOS 工作流。
2. 在测试 Mac 上检查首次打开、截图授权和从上一版升级的体验。确认可以公开分发后，在要发布的提交上创建并推送版本标签。以下命令会读取当前版本号。

   ```sh
   version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
   git tag "v$version"
   git push origin "refs/tags/v$version"
   ```

3. 在 [GitHub Actions](https://github.com/akisaya/oreoshot/actions/workflows/macos.yml) 查看标签任务。标签必须符合 `v主版本.次版本.修订号` 格式，并与应用版本一致。任务成功后，安装包会自动出现在 [Releases](https://github.com/akisaya/oreoshot/releases)。
4. 下载该版本的 ZIP 和同名的 `.sha256` 文件。在下载目录运行 `shasum -a 256 -c OreoShot-1.3.18-macOS-arm64.zip.sha256`，将示例版本替换为本次版本。

## 签名和权限

默认无需配置任何密钥。测试包使用临时签名（ad hoc），没有发布证书时 Release 也沿用该签名。构建内容变化后，macOS 可能再次要求录屏授权。[Apple 对应用身份的说明](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)介绍了签名与版本识别的关系。

每次构建还会在独立目录用一次性证书试签，核对解压后的证书和校验值，并检查钥匙串搜索列表已恢复。试签不读取发布密钥，也不会覆盖供下载的测试包。

**可选的固定发布签名**　若要让 Release 延续同一个签名身份，请准备一张专用于发布的代码签名证书和配套私钥，导出为带密码的 `.p12` 文件。保留备份，后续版本复用同一身份。本机开发证书的私钥不可导出，继续仅供本机构建使用。

在仓库的 **Settings → Environments** 新建 `macos-release`，限制为受信任的版本标签。若该环境启用了人工审批，发布任务会等审批通过后再继续。仅在该环境的 **Environment secrets** 配置下列两项，详见 [GitHub 签名指南](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications)。

| 名称 | 内容 |
| --- | --- |
| `OREOSHOT_SIGNING_P12` | 包含一个签名身份的 P12 文件的 Base64 内容 |
| `OREOSHOT_SIGNING_PASSWORD` | 导出该文件时使用的密码 |

[发布脚本](../Scripts/prepare-release.sh)只在标签任务中将证书导入临时钥匙串。仅配置一项、证书无法导入或签名验证失败都会中止发布。切勿把证书私钥、Base64 内容或密码提交到仓库。

固定自签名可以减少因签名身份变化导致的重复授权。当前工作流不执行 Apple 公证，首次打开可能仍需[手动确认](https://support.apple.com/zh-cn/102445)。如果以后希望通过 Gatekeeper 的常规分发检查，需要配置 Developer ID Application 签名、强化运行时、安全时间戳和 [Apple 公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。

## 本地签名

日常构建运行 `./Scripts/build.sh`，生成 `dist/OreoShot.app` 和 `dist/OreoShot-macOS-arm64.zip`。默认使用本机开发证书。

如果你维护发布版本，且登录钥匙串中已有与 CI 相同的证书和私钥，可以按指纹切换本机签名。运行以下命令，核对列表中的证书与发布版一致后，输入对应的 40 位 SHA-1 指纹。普通开发者无需获取发布私钥。

```sh
security find-identity -p codesigning
read -r identity
./Scripts/setup-signing.sh --identity "$identity" && ./Scripts/build.sh
```

选择只需执行一次。再次运行 `./Scripts/setup-signing.sh` 会检查当前身份。若证书或私钥缺失，构建会停止。切换前的指纹保存在 `~/Library/Application Support/OreoShot/signing-identity.previous`，需要回退时可以用同一命令指定原指纹。

## 本地验证

```sh
./Scripts/test.sh
./Scripts/build.sh --ci
./Scripts/test-release.sh
./Scripts/prepare-release.sh "v$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
```

测试包位于 `dist/ci/`，待发布的文件位于 `dist/release/`。`--ci` 不会使用或更改日常构建的签名配置。
