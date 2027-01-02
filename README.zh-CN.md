<div align="center">
  <h1>Tidemark</h1>

  <p>停靠在屏幕边缘，显示Claude Code和Codex额度。</p>

  <p>
    <img src="https://img.shields.io/badge/platform-macOS_15+-34C759" alt="macOS 15+" />
    <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT License" />
  </p>

  <p><a href="README.md">English</a></p>

  <img src="docs/images/dashboard.png" width="428" alt="显示Claude Code和Codex额度与用量的Tidemark面板" />
</div>

## 概览

Tidemark平时是屏幕边缘的一小块玻璃标签。鼠标悬停时浮现带额度摘要的球体，点击即可打开面板。可单独使用，搭配[CC Switch](https://github.com/farion1231/cc-switch)体验最佳。

<p align="center">
  <img src="docs/images/companion.gif" width="368" alt="停靠标签变形为带额度摘要的球体" />
</p>

- 显示Claude Code和Codex的剩余额度与重置时间，包括CC Switch托管的所有账户。
- 周额度消耗偏快时，面板会显示预计用完的时间。5小时额度仅在消耗很快时提醒。
- 显示来自CC Switch历史记录的token用量和估算费用。
- 缺失或过期的数据显示为未知并标注时间，绝不显示为满额。

## 安装

从[Releases](../../releases/latest)下载最新的`.dmg`，将Tidemark拖入“应用程序”。需要macOS 15或更高版本；macOS 26可获得Liquid Glass外观。

## 使用

- **点击**球体打开或关闭面板，**Option点击**或**右键点击**可固定面板。
- **拖动**球体可移到其他屏幕边缘。找不到时，可用菜单栏图标中的 **Show Companion** 或 **Reset Position**。
- 按<kbd>⌘</kbd><kbd>,</kbd>打开设置，可设置全局快捷键、选择显示哪些账户，并调整额度与重置时间的显示方式。

## 数据与隐私

Tidemark读取`~/.claude`、`~/.codex`和`~/.cc-switch`，不会修改它们。默认不发起任何网络请求。

**Live Usage**（默认关闭）会使用你已有的登录凭据，向Claude和Codex查询当前额度。关闭后仅使用本地读数。

Tidemark会自动识别CC Switch托管的Claude账户。开启Live Usage后，Claude Code会逐个刷新额度，无需切换当前账户。Tidemark不读取Claude的登录凭据。

对于当前未使用的Codex账户，可在Settings > Accounts中登录，之后Tidemark会自行更新其额度。未登录时，Tidemark会保存Codex所用访问令牌的副本，自签发起约10天内有效。两者都存放在钥匙串中；Tidemark不会续期或修改Codex和CC Switch的登录凭据。

使用历史需要CC Switch。Claude Code和当前Codex账户的额度不依赖CC Switch。

**网页仪表盘**（默认关闭）每5分钟向[自托管服务器](Server/README.md)上传所有可见账户的套餐额度用量和全部用量历史。历史包含按小时、日期、应用和模型名称汇总的Token数、费用和请求数。隐藏账户后，下次上传不再包含该账户的套餐额度，但历史仍包括其用量。请求日志、邮箱地址、账户ID和服务商凭据都留在Mac上。

在Settings > Web中填写服务器的HTTPS地址和上传密钥，再打开Upload usage。网站使用单独的访问密码，页面会自动更新。关闭上传后，服务器会保留最后一次上传的数据。

## 构建

```sh
make build   # 构建应用
make run     # 构建并重新启动
make install # 构建Release版本，安装到/Applications并启动
make test    # 运行引擎和数据测试
make dmg     # 签名并公证的DMG，输出到build/release
make release VERSION=x.y.z   # 构建并发布GitHub release
```

发布构建需要Node.js 20或更高版本和`create-dmg`（`npm install --global create-dmg`）。
应用使用Xcode中登录的开发者账户签名并公证。
设置`NOTARY_PROFILE`为`notarytool`钥匙串配置，即可同时公证DMG并装订公证票据。

## 许可证

MIT，详见[LICENSE](LICENSE)。
