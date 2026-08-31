<p align="center">
  <img src="Resources/AppIcon-1024.png" width="136" alt="Limitline app icon">
</p>

<h1 align="center">Limitline for Codex</h1>

<p align="center">
  把 Codex 剩余额度、重置时间与 Token 活动放在抬眼可见的地方。
</p>

<p align="center">
  <a href="https://github.com/Goodnight-dearlamb/limitline-for-codex/releases/latest"><strong>下载 macOS 版</strong></a>
  ·
  <a href="#从源码构建">从源码构建</a>
  ·
  <a href="#工作原理">工作原理</a>
</p>

> [!IMPORTANT]
> Limitline 是独立的社区工具，与 OpenAI 没有隶属、赞助或背书关系。Codex app-server 与系统模态 Touch Bar 接口都可能随 Codex 或 macOS 更新而变化。

## 界面预览

<p align="center">
  <img src="docs/limitline-desktop.png" width="720" alt="Limitline 菜单栏额度与桌面主面板">
</p>

<p align="center"><sub>菜单栏额度提示与完整桌面主面板</sub></p>

<p align="center">
  <img src="docs/limitline-touch-bar.png" width="100%" alt="Limitline 在真实 Touch Bar 上展示的额度与 Token 数据">
</p>

<p align="center"><sub>真实 Touch Bar：剩余额度、重置时间与 Token 活动一行完整展示</sub></p>

## 一眼能看到什么

| 位置 | 展示内容 |
| --- | --- |
| 菜单栏 | 每个已返回额度窗口的剩余比例，例如 `5h 76% · 周 39%` |
| 主面板 | 当前约束额度、已用进度、重置倒计时与其他同时生效额度 |
| 活动记录 | 累计 Token、连续使用时间、单日最高 Token、日均 Token |
| Touch Bar | 当前约束额度与重置时间，以及四项活动记录 |

其他能力：

- 根据真实响应兼容 Plus 双窗口、Pro 单窗口及未知周期
- 每 5 分钟自动刷新，也可以随时手动刷新
- 展示 Credits 余额与可用重置次数
- Touch Bar 支持“Codex 位于前台时显示”“始终显示”“关闭”
- 提供 Control Strip 入口和登录时启动
- 没有 Touch Bar 的 Mac 也能完整使用菜单栏主面板
- 不需要 API Key，不包含第三方依赖或遥测

## 安装

首个 Release 同时提供 Apple Silicon 与 Intel 两个压缩包：

1. Apple Silicon（M1 及更新芯片）下载 [`Limitline-v0.1.0-macOS-arm64.zip`](https://github.com/Goodnight-dearlamb/limitline-for-codex/releases/latest/download/Limitline-v0.1.0-macOS-arm64.zip)；Intel Mac 下载 [`Limitline-v0.1.0-macOS-x86_64.zip`](https://github.com/Goodnight-dearlamb/limitline-for-codex/releases/latest/download/Limitline-v0.1.0-macOS-x86_64.zip)。
2. 解压并将 `Limitline.app` 拖入“应用程序”。
3. 启动 Limitline；它会常驻菜单栏。

需要 macOS 13 或更高版本，以及已经安装并登录的 Codex 桌面应用或 CLI。

> [!NOTE]
> 当前下载包使用 ad-hoc 签名，尚未经过 Apple Developer ID 公证。首次打开若被 Gatekeeper 拦截，请在 Finder 中按住 Control 点击 App 并选择“打开”，或前往“系统设置 → 隐私与安全性”确认打开。源码构建不受此说明影响。

## 使用方式

菜单栏文字会标明额度周期，避免多个百分比无法区分：

```text
5h 76% · 周 39%
```

点击菜单栏项目查看完整面板。大字号百分比表示“当前约束窗口”的剩余额度；其下轨道表示本周期已用，两者不会重复表达同一个数字。右上角可以刷新数据或打开独立设置窗口。

### Touch Bar

设置页提供三种模式：

- Codex 位于前台时显示
- 始终显示
- 关闭

Touch Bar 空间有限，因此只展示当前约束窗口，并在标题中标明 `5h 剩余`、`每周剩余` 或真实返回的其他周期。其他额度仍会完整列在主面板中。

系统模态 Touch Bar 与 Control Strip 入口使用运行时检测的未公开 AppKit/DFRFoundation 接口；系统不支持时，设置会自动禁用，不影响菜单栏功能。

## 额度逻辑

不同 Codex 套餐返回的额度窗口并不完全相同。Limitline 不根据 Plus、Pro 等套餐名称猜测，而是遵循账户的实际响应：

1. 优先读取 `rateLimitsByLimitId["codex"]`。
2. 排除不能代表账户通用额度的模型专属桶。
3. 按持续时间识别 5 小时、每周或其他通用窗口。
4. 将剩余额度最低的一项标记为“当前约束”。
5. 其他返回窗口作为“同时生效”额度完整列出。
6. 没有返回的窗口不会显示，也不会预留空位。

因此，Plus 用户可能同时看到 5 小时与每周额度；Pro 或其他套餐如果只返回一个窗口，面板就保持单窗口布局。

## 工作原理

Limitline 会短暂启动本机 Codex 自带的：

```text
codex app-server --stdio
```

随后发送两个只读请求：

```text
account/rateLimits/read
account/usage/read
```

得到结果后子进程随即结束。账户统计不可用时，相应位置显示 `—`，不会伪造为 0，也不会影响额度展示。日均 Token 按返回历史首日至末日的完整自然日区间计算，缺失日期按 0 计入。

## 隐私

- 所有处理都在本机完成
- 不要求或保存 API Key
- 不读取或保存 Cookie、Access Token
- 不上传额度、Token 统计或账户信息
- 不包含遥测或第三方分析服务
- 当前版本不扫描 Codex 会话，也不启用等待输入或授权提醒

## 从源码构建

需要 Xcode Command Line Tools：

```bash
swift test
./scripts/build-app.sh release
open "dist/Limitline.app"
```

构建脚本默认生成当前 Mac 架构的 App；发布者也可以把 `arm64` 或 `x86_64` 作为第二个参数进行交叉构建。主要目录：

```text
Sources/CodexMeter/            应用源码
Tests/CodexMeterTests/         解析、兼容性与布局测试
Resources/                     Info.plist 与应用图标
scripts/build-app.sh           App 构建与组装
scripts/render-app-icon.swift  可重复生成 PNG 与 ICNS 图标
```

测试覆盖通用额度优先级、Plus 双窗口、单窗口响应、未知周期、Token 统计、弹窗定位与兼容状态解析。

## 已知限制

- Codex app-server 目前不是面向第三方应用承诺稳定性的公共接口。
- 应用只能展示当前 Mac 上已登录账户返回的数据。
- Token 活动统计取决于本机 Codex 版本是否提供对应字段。
- Touch Bar 常驻与 Control Strip 功能可能随 macOS 更新失效。
- 未公开 Touch Bar 接口使当前实现不适合直接提交 Mac App Store。
- 当前 Release 尚未使用 Developer ID 签名和公证。

## 参与贡献

欢迎提交 Issue 和 Pull Request。修改额度解析时，请同时提交响应样例与测试；修改紧凑界面时，请检查长数字、中文倒计时和缺失数据，确保不出现省略号或遮挡。

## License

本项目采用 [PolyForm Noncommercial License 1.0.0](LICENSE)：允许个人及非商业用途使用、修改和再分发；商业用途需要另行取得许可。

由于包含“禁止商业使用”的限制，本项目属于 **source-available（源码可用）**，不属于 OSI 定义的开源软件。完整法律条款以 [`LICENSE`](LICENSE) 为准。
